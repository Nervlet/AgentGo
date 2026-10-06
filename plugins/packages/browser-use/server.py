"""Configure the upstream MCP server; browser actions remain upstream code."""
import asyncio
import json
import os
import sys
import signal
from pathlib import Path
from urllib.parse import urlparse, unquote

os.environ["ANONYMIZED_TELEMETRY"] = "false"
os.environ["BROWSER_USE_LOGGING_LEVEL"] = "critical"
os.environ["BROWSER_USE_SETUP_LOGGING"] = "false"
os.environ["BROWSER_USE_HEADLESS"] = "true"
os.environ["BROWSER_USE_CONFIG_DIR"] = str(Path(os.environ["AGENTGO_BROWSER_DATA"]) / "config")

from browser_use.mcp.server import BrowserUseServer

async def main():
    task = asyncio.current_task()
    loop = asyncio.get_running_loop()
    for sig in (signal.SIGTERM, signal.SIGINT):
        loop.add_signal_handler(sig, task.cancel)
    data = Path(os.environ["AGENTGO_BROWSER_DATA"])
    data.mkdir(parents=True, exist_ok=True, mode=0o700)
    server = BrowserUseServer()
    # Do not inherit the user's standalone Browser Use LLM keys or profile.
    server.config = {"browser_profile": {"file_system_path": str(data / "files")}, "llm": {}}
    init = server._init_browser_session
    async def configured_init(*args, **kwargs):
        kwargs.update(headless=True, keep_alive=False, enable_default_extensions=False, user_data_dir=str(data / "profile"),
                      downloads_path=str(data / "downloads"),
                      executable_path=os.environ["AGENTGO_BROWSER_EXECUTABLE"],
                      chromium_sandbox=os.environ.get("AGENTGO_BROWSER_NO_SANDBOX") != "1")
        if proxy_url := os.environ.get("HTTPS_PROXY"):
            proxy = urlparse(proxy_url)
            kwargs["proxy"] = {"server": f"{proxy.scheme}://{proxy.hostname}:{proxy.port}",
                               "bypass": "localhost,127.0.0.1,::1"}
            if proxy.username:
                kwargs["proxy"].update(username=unquote(proxy.username), password=unquote(proxy.password or ""))
        await init(*args, **kwargs)
    server._init_browser_session = configured_init
    if "--check" in sys.argv:
        # Test the engine and OS libraries before publishing an installation.
        await configured_init()
        await server.browser_session.kill()
        print(json.dumps({"ready": True}))
    else:
        try:
            await server.run()
        finally:
            if server.browser_session:
                await server.browser_session.kill()

if __name__ == "__main__":
    asyncio.run(main())
