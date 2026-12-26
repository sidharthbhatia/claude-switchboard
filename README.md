# Claude Switchboard

A tiny Mac menu bar app that turns Claude Code skills, MCP servers and plugins on and off.

<img src="docs/window.png" width="340" alt="Claude Switchboard window with switches for skills and skill groups">

*Sample data.*

- A switch for every skill, MCP server and installed plugin, with search.
- All On / All Off, and one switch for each group of skills that share a first word.
- Start at Login (on at first run; turn it off under the gear), Uninstall and Quit.
- No Accessibility or Automation permission. A single Swift file with no dependencies.

## Install

Needs macOS 13 or newer. Paste this into Terminal:

```sh
curl -fsSL https://raw.githubusercontent.com/sidharthbhatia/claude-switchboard/main/install.sh | bash
```

It installs into `~/Applications` without sudo and opens the app. Look for the grid of nine dots in the menu bar. Run the same line again to update.

The app is ad-hoc signed and not notarized. If you download the zip from Releases in a browser instead, macOS will block the first launch: allow it under System Settings > Privacy & Security > Open Anyway. The Intel build has not been run on an Intel Mac.

## Build it yourself

Needs the Xcode Command Line Tools (`xcode-select --install`).

```sh
git clone https://github.com/sidharthbhatia/claude-switchboard.git
cd claude-switchboard
./build.sh
ditto -x -k dist/ClaudeSwitchboard.zip ~/Applications
```

## What it changes

- **Skills:** moves folders between `~/.claude/skills` and `~/.claude/skills-off`.
- **MCP servers:** edits only `deniedMcpServers` in `~/.claude/settings.json`, keeping the previous file as `settings.json.bak`. Restart Claude Code to apply.
- **Plugins:** edits only `enabledPlugins` in the same file, with the same backup. Lists plugins installed for your user. Turning one off also turns off everything it brings (its skills, MCP servers and hooks). Restart Claude Code to apply.

All On turns everything on; it does not restore an earlier mix.

Not covered: project-only, built-in and claude.ai-synced plugins, single skills or MCP servers inside a plugin, synced skills, servers listed only in a project's `.mcp.json`, and Claude Desktop.

## Testing without touching your settings

Set `CLAUDE_SWITCHBOARD_HOME` to a throwaway folder, then run the app's binary with `--list`, `--skill on|off <name>`, `--mcp on|off <name>`, `--plugin on|off <name@marketplace>`, `--snapshot <file.png>` or `--check-window`.

## License

MIT. Not affiliated with or endorsed by Anthropic.
