"""Loopback-only test double. The sole destination is the integration test archive."""
import asyncio
import sys


async def serve(reader, writer):
    mirror = None
    try:
        version, count = await reader.readexactly(2)
        assert version == 5 and 0 in await reader.readexactly(count)
        writer.write(b'\x05\x00')
        await writer.drain()
        assert await reader.readexactly(4) == b'\x05\x01\x00\x03'
        length = (await reader.readexactly(1))[0]
        assert await reader.readexactly(length) == b'archive.test'
        assert int.from_bytes(await reader.readexactly(2), 'big') == 8080
        remote, mirror = await asyncio.open_connection('127.0.0.1', int(sys.argv[1]))
        writer.write(b'\x05\x00\x00\x01\x7f\x00\x00\x01\x00\x00')
        await writer.drain()

        async def copy(source, dest):
            while chunk := await source.read(16384):
                dest.write(chunk)
                await dest.drain()
            dest.close()

        await asyncio.gather(copy(reader, mirror), copy(remote, writer))
    finally:
        if mirror:
            mirror.close()
        writer.close()


async def main():
    server = await asyncio.start_server(serve, '127.0.0.1', 0)
    print(server.sockets[0].getsockname()[1], flush=True)
    async with server:
        await server.serve_forever()


if __name__ == '__main__':
    asyncio.run(main())
