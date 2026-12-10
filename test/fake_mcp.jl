using JSON
while !eof(stdin)
    line = readline(stdin)
    isempty(strip(line)) && continue
    req = JSON.parse(line)
    method = get(req, "method", "")
    id = get(req, "id", nothing)
    if method == "initialize"
        result = Dict("protocolVersion" => "2024-11-05", "capabilities" => Dict(), "serverInfo" => Dict("name" => "fake", "version" => "0.1"))
        print(JSON.json(Dict("jsonrpc" => "2.0", "id" => id, "result" => result)) * "\n")
    elseif method == "tools/list"
        result = Dict("tools" => [Dict("name" => "echo", "description" => "echo text", "inputSchema" => Dict("type" => "object", "properties" => Dict("text" => Dict("type" => "string", "description" => "text")), "required" => ["text"]))])
        print(JSON.json(Dict("jsonrpc" => "2.0", "id" => id, "result" => result)) * "\n")
    elseif method == "tools/call"
        args = get(req["params"], "arguments", Dict())
        result = Dict("content" => [Dict("type" => "text", "text" => String(get(args, "text", "")))])
        print(JSON.json(Dict("jsonrpc" => "2.0", "id" => id, "result" => result)) * "\n")
    end
    flush(stdout)
end