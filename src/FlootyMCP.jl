module FlootyMCP

using JSON
using FlootyBase: Tool, ToolParameter

export MCPClient, MCPError
export register_mcp_server!, unregister_mcp_server!, close_all_mcp!
export mcp_tools, mcp_tool_definitions, call_mcp_tool!
export list_mcp_tools!, call_mcp_tool_on!

struct MCPError <: Exception
    message::String
end
Base.showerror(io::IO, err::MCPError) = print(io, err.message)

mutable struct MCPClient
    name::String
    io::IO
    lock::ReentrantLock
    next_id::Ref{Int}
end

const MCP_SERVERS = Dict{String,MCPClient}()
const MCP_SERVERS_LOCK = ReentrantLock()

function _write_message!(client::MCPClient, message::Dict{String,Any})
    write(client.io, JSON.json(message) * "\n")
    flush(client.io)
    return nothing
end

function _request!(client::MCPClient, method::AbstractString, params::Dict{String,Any} = Dict{String,Any}())
    lock(client.lock) do
        client.next_id[] += 1
        id = client.next_id[]
        _write_message!(client, Dict(
            "jsonrpc" => "2.0",
            "id" => id,
            "method" => String(method),
            "params" => params,
        ))
        while true
            line = readline(client.io)
            isempty(strip(line)) && continue
            obj = try
                JSON.parse(line)
            catch
                continue
            end
            obj isa JSON.Object || continue
            get(obj, "id", nothing) == id && return obj
        end
    end
end

function _notify!(client::MCPClient, method::AbstractString, params::Dict{String,Any} = Dict{String,Any}())
    lock(client.lock) do
        _write_message!(client, Dict(
            "jsonrpc" => "2.0",
            "method" => String(method),
            "params" => params,
        ))
    end
    return nothing
end

function initialize!(client::MCPClient)
    response = _request!(client, "initialize", Dict(
        "protocolVersion" => "2024-11-05",
        "capabilities" => Dict{String,Any}(),
        "clientInfo" => Dict("name" => "Flooty", "version" => "0.1.0"),
    ))
    _notify!(client, "notifications/initialized", Dict{String,Any}())
    return response
end

function list_mcp_tools!(client::MCPClient)
    response = _request!(client, "tools/list", Dict{String,Any}())
    result = get(response, "result", Dict{String,Any}())
    tools = get(result, "tools", Any[])
    return tools isa AbstractVector ? tools : Any[]
end

function call_mcp_tool_on!(client::MCPClient, tool::AbstractString, arguments::AbstractDict = Dict{String,Any}())
    response = _request!(client, "tools/call", Dict(
        "name" => String(tool),
        "arguments" => Dict{String,Any}(String(k) => v for (k, v) in arguments),
    ))
    if haskey(response, "error")
        err = response["error"]
        throw(MCPError(String(get(err, "message", "MCP tool call failed"))))
    end
    result = get(response, "result", Dict{String,Any}())
    content = get(result, "content", Any[])
    parts = String[]
    for item in (content isa AbstractVector ? content : Any[])
        item isa JSON.Object || continue
        get(item, "type", "text") == "text" || continue
        push!(parts, String(get(item, "text", "")))
    end
    return isempty(parts) ? JSON.json(result) : join(parts, "\n")
end

function start_mcp!(name::AbstractString, command::Cmd)
    io = open(pipeline(command, stderr = devnull), "r+")
    client = MCPClient(String(name), io, ReentrantLock(), Ref(0))
    initialize!(client)
    lock(MCP_SERVERS_LOCK) do
        MCP_SERVERS[String(name)] = client
    end
    return client
end

register_mcp_server!(name::AbstractString, command::Cmd) = start_mcp!(name, command)

function unregister_mcp_server!(name::AbstractString)
    client = lock(MCP_SERVERS_LOCK) do
        pop!(MCP_SERVERS, String(name), nothing)
    end
    client === nothing && return false
    try; close(client.io); catch; end
    return true
end

close_all_mcp!() = begin
    names = lock(MCP_SERVERS_LOCK) do; collect(keys(MCP_SERVERS)); end
    for name in names
        unregister_mcp_server!(name)
    end
    return nothing
end

function _tool_parameters(schema)
    schema isa JSON.Object || return ToolParameter[]
    properties = get(schema, "properties", Dict{String,Any}())
    required = Set{String}(String(v) for v in get(schema, "required", Any[]))
    params = ToolParameter[]
    for key in keys(properties)
        prop = properties[key]
        prop isa JSON.Object || continue
        push!(params, ToolParameter(
            String(key),
            String(get(prop, "type", "string")),
            String(get(prop, "description", ""));
            required = key in required,
            default = get(prop, "default", nothing),
        ))
    end
    return params
end

function mcp_tool_definitions()
    defs = Tool[]
    clients = lock(MCP_SERVERS_LOCK) do; collect(values(MCP_SERVERS)); end
    for client in clients
        tools = try list_mcp_tools!(client) catch; Any[] end
        for tool in tools
            tool isa JSON.Object || continue
            name = String(get(tool, "name", ""))
            isempty(name) && continue
            push!(defs, Tool(
                "mcp_" * client.name * "__" * name,
                String(get(tool, "description", "")),
                _tool_parameters(get(tool, "inputSchema", Dict{String,Any}())),
            ))
        end
    end
    return defs
end

mcp_tools() = mcp_tool_definitions()

function call_mcp_tool!(full_name::AbstractString, arguments::AbstractDict = Dict{String,Any}())
    parts = split(String(full_name), "__"; limit = 2)
    length(parts) == 2 || throw(MCPError("invalid MCP tool name: $full_name"))
    startswith(parts[1], "mcp_") || throw(MCPError("invalid MCP tool name: $full_name"))
    server = parts[1][5:end]
    tool = parts[2]
    client = lock(MCP_SERVERS_LOCK) do; get(MCP_SERVERS, server, nothing); end
    client === nothing && throw(MCPError("unknown MCP server: $server"))
    return call_mcp_tool_on!(client, tool, arguments)
end

end