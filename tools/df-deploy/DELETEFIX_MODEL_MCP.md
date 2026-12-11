# Delete Fix automatic debug model MCP

The app and this MCP server share `~/Library/Application Support/Delete Fix/auto_debug_models.json`.
Default: `gpt-6-luna` at `medium` reasoning effort, then `gemini-4-hydrogen-medium`.
The Luna route asks the connected Only Chat Account Router for a read-only patch proposal;
the patch must pass the existing-file and path checks before application. If that route is
unavailable, Delete Fix falls back to the selected Antigravity model.

Add this server to an MCP client configuration, replacing the path if Delete Fix source is
installed elsewhere:

```json
{
  "mcpServers": {
    "deletefix-model-settings": {
      "command": "~/.local/bin/deletefix-model-mcp",
      "args": []
    }
  }
}
```

Available tools:

- `get_deletefix_auto_debug_models`
- `set_deletefix_auto_debug_models` with optional `primaryModel`, `primaryEffort`, and `fallbackModel`

The app exposes the same choices under **Build · Terminal · Android → Automatic debug model**.
