using FlootyMCP
using Test

@testset "FlootyMCP" begin
    script = joinpath(@__DIR__, "fake_mcp.jl")
    client = FlootyMCP.start_mcp!("fake", `julia --project=$(Base.active_project()) $script`)
    try
        tools = FlootyMCP.mcp_tools()
        @test length(tools) == 1
        @test tools[1].name == "mcp_fake__echo"
        @test FlootyMCP.call_mcp_tool!("mcp_fake__echo", Dict("text" => "hello")) == "hello"
    finally
        FlootyMCP.unregister_mcp_server!("fake")
    end
end