"""`mneme-media-mcp`: the Jellyfin and Immich tools as a stdio MCP server.

Configured by environment so a key never appears in a process list:
MEDIA_JELLYFIN_URL, MEDIA_JELLYFIN_KEY, MEDIA_IMMICH_URL, MEDIA_IMMICH_KEY.
"""

from __future__ import annotations

import asyncio
import os

import aiohttp

import mcp_endpoint
from media import MediaTools


async def _main() -> None:
    async with aiohttp.ClientSession() as session:
        tools = MediaTools(
            jellyfin_url=os.environ.get("MEDIA_JELLYFIN_URL", ""),
            jellyfin_key=os.environ.get("MEDIA_JELLYFIN_KEY", ""),
            immich_url=os.environ.get("MEDIA_IMMICH_URL", ""),
            immich_key=os.environ.get("MEDIA_IMMICH_KEY", ""),
            session_factory=lambda: session,
        )
        await mcp_endpoint.serve_stdio(tools, name="mneme-media")


def main() -> None:
    asyncio.run(_main())


if __name__ == "__main__":
    main()
