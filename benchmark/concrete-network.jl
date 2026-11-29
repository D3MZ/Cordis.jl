using Cordis, Test
import Sockets

function copybuffer(source,destination)
    seekstart(source)
    truncate(destination,0)
    seekstart(destination)
    Cordis.copybody!(destination,source)
end

function copybuffer(source,destination,scratch)
    seekstart(source)
    truncate(destination,0)
    seekstart(destination)
    Cordis.copybody!(destination,source,scratch)
end

function addressbytes(destination,address)
    truncate(destination,0)
    seekstart(destination)
    Cordis.writeaddress(destination,address,"")
end

function readreply(source)
    seekstart(source)
    Cordis.socks5reply!(source)
end

function zerobytes(operation)
    operation()
    @allocated operation()
end

@testset "Concrete network buffers and values" begin
    source=IOBuffer("known body")
    destination=IOBuffer(sizehint=64)
    scratch=Vector{UInt8}(undef,4)
    @test zerobytes(()->copybuffer(source,destination)) == 0
    @test String(take!(destination)) == "known body"
    buffered=IOBuffer(sizehint=64)
    @test zerobytes(()->copybuffer(source,buffered,scratch)) == 0
    @test String(take!(buffered)) == "known body"
    @test_throws BoundsError copybuffer(source,destination,UInt8[])
    ipv4output=IOBuffer(sizehint=64)
    ipv6output=IOBuffer(sizehint=64)
    ipv4=Sockets.IPv4("127.0.0.1")
    ipv6=Sockets.IPv6("::1")
    @test zerobytes(()->addressbytes(ipv4output,ipv4)) == 0
    @test take!(ipv4output) == UInt8[1,127,0,0,1]
    @test zerobytes(()->addressbytes(ipv6output,ipv6)) == 0
    @test take!(ipv6output) == UInt8[4;zeros(UInt8,15);1]
    reply=IOBuffer(UInt8[5,0,0,1,127,0,0,1,0,0])
    @test zerobytes(()->readreply(reply)) == 0
    response=HTTPResponse(200,"known body")
    request=ServerRequest("POST","/";body="known body",params=(id=7,))
    @test (@inferred (value->value.body)(response)) === "known body"
    @test (@inferred (value->value.params)(request)) === (id=7,)
    @test zerobytes(()->Cordis.encodebody(getfield(response,:body))) == 0
    context=Context()
    cancellation=Cordis.requestcancellation(nothing)
    before=length(context.fiber.effects)
    try
        @test zerobytes(()->dispose(Cordis.requestdeadline(context,cancellation,0))) == 0
        @test length(context.fiber.effects) == before
    finally
        wait(dispose(context))
    end
end

@testset "Network boundary behavior" begin
    original=Dict{Symbol,Any}(:method=>"GET",:timeout=>3)
    merged=Cordis.httpoptions(original,nothing,(method="POST",),(timeout=7,))
    @test merged == Dict{Symbol,Any}(:method=>"POST",:timeout=>7)
    @test original == Dict{Symbol,Any}(:method=>"GET",:timeout=>3)
    incoming=Dict("a"=>"one","b"=>"two","connection"=>" x-REMOVE , x-extra ","x-remove"=>"yes","x-extra"=>"yes","cookie"=>"token","keep"=>"yes")
    plan=Cordis.ProxyHeaderPlan(Dict("a"=>"b","b"=>"a"),true)
    @test Cordis.plannedheaders(incoming,plan) == Dict("a"=>"two","b"=>"one","keep"=>"yes")
    @test haskey(incoming,"x-remove")
    @test_throws HTTPError Cordis.socks5reply!(IOBuffer(UInt8[5,0]))
    @test_throws HTTPError Cordis.socks5reply!(IOBuffer(UInt8[5,1,0,1]))
    @test_throws HTTPError Cordis.socks5reply!(IOBuffer(UInt8[5,0,0,2]))
    @test_throws EOFError Cordis.socks5reply!(IOBuffer(UInt8[5,0,0,1,127]))
    @test Cordis.socks5reply!(IOBuffer(UInt8[5,0,0,1,127,0,0,1,0,0])) === nothing
    @test detectfiletype(UInt8[0xff,0xd8,0xff,0xe0]) == (ext="jpg",mime="image/jpeg")
    @test detectfiletype(zeros(UInt8,512)) === nothing
    @test detectfiletype(UInt8[0xfe,0xff]) === nothing
end
