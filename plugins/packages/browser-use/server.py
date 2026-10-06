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
from browser_use.browser.profile import BrowserProfile
from browser_use.browser.session import BrowserSession

def use_owned_profile(profile_path, save_cookies):
    # Upstream 0.13.10 copies Chrome profiles into a temporary directory.
    # Our per-conversation directory is private and has one browser owner.
    # Retain upstream protection for every profile outside that directory.
    original_copy = BrowserProfile._copy_profile
    def copy_external_profile(profile):
        if profile.user_data_dir is not None and Path(profile.user_data_dir).resolve() == profile_path:
            return
        original_copy(profile)
    BrowserProfile._copy_profile = copy_external_profile
    original_kill = BrowserSession.kill
    async def close_owned_browser(session):
        if session.browser_profile.user_data_dir is not None and Path(session.browser_profile.user_data_dir).resolve() == profile_path:
            await save_cookies(session)
            # Chrome must flush cookies and origin storage before its process is terminated.
            session._intentional_stop = True
            try:
                await asyncio.wait_for(session.cdp_client.send.Browser.close(), timeout=5)
            except Exception:
                pass  # A disconnected or crashed browser still needs upstream cleanup.
        await original_kill(session)
    BrowserSession.kill = close_owned_browser

async def main():
    task = asyncio.current_task()
    loop = asyncio.get_running_loop()
    for sig in (signal.SIGTERM, signal.SIGINT):
        loop.add_signal_handler(sig, task.cancel)
    data = Path(os.environ["AGENTGO_BROWSER_DATA"])
    data.mkdir(parents=True, exist_ok=True, mode=0o700)
    profile_path = (data / "profile").resolve()
    profile_path.mkdir(parents=True, exist_ok=True, mode=0o700)
    cookies_path = data / "cookies.json"
    async def save_cookies(session):
        if not session.is_cdp_connected:
            return
        # Chrome's keychain may be unavailable on an SSH host. Use upstream's
        # storage-state API for cookies; the owned profile retains other storage.
        state = await asyncio.wait_for(session.export_storage_state(), timeout=5)
        temporary = cookies_path.with_suffix(".json.tmp")
        with os.fdopen(os.open(temporary, os.O_CREAT | os.O_TRUNC | os.O_WRONLY, 0o600), "w") as output:
            json.dump(state, output)
        os.replace(temporary, cookies_path)
    use_owned_profile(profile_path, save_cookies)
    server = BrowserUseServer()
    # Do not inherit the user's standalone Browser Use LLM keys or profile.
    server.config = {"browser_profile": {"file_system_path": str(data / "files")}, "llm": {}}
    init = server._init_browser_session
    async def configured_init(*args, **kwargs):
        storage_state = json.loads(cookies_path.read_text()) if cookies_path.exists() else {"cookies": [], "origins": []}
        kwargs.update(headless=True, keep_alive=False, enable_default_extensions=False, user_data_dir=str(profile_path),
                      storage_state=storage_state,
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
        if Path(server.browser_session.browser_profile.user_data_dir).resolve() != profile_path:
            await server.browser_session.kill()
            raise RuntimeError("Browser must use the conversation's persistent profile")
    server._init_browser_session = configured_init
    execute = server._execute_tool
    async def execute_and_save(*args, **kwargs):
        try:
            return await execute(*args, **kwargs)
        finally:
            if server.browser_session:
                await save_cookies(server.browser_session)
    server._execute_tool = execute_and_save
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
