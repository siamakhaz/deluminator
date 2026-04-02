# Deluminator

**One command to configure [OpenCode](https://opencode.ai) with the perfect agent setup for your system.**

Deluminator is an interactive wizard that auto-discovers your available LLM models, uses AI to generate an optimal multi-agent configuration, and applies it -- all in under two minutes.

```
    +==============================================================+
    |                                                              |
    |              DELUMINATOR  v1.0.0                             |
    |              OpenCode Auto-Configuration Wizard              |
    |                                                              |
    +==============================================================+
```

---

## Why Deluminator?

Setting up OpenCode agents manually means juggling model names, cost tiers, permission rules, and JSON syntax. Deluminator does it all for you:

- **Auto-discovers** every model available from your authenticated providers
- **AI-generates** an optimal 10-agent configuration mapped across cost tiers
- **Lets you iterate** -- regenerate with natural language ("make it cheaper", "use only GitHub Copilot models")
- **Smart-merges** into your existing config -- preserves your theme, MCP servers, and other settings
- **Works everywhere** -- PowerShell 5.1+ on Windows, Bash on Linux/macOS/WSL

---

## Quick Start

### Linux / macOS / WSL

```bash
curl -fsSL https://raw.githubusercontent.com/siamak-zanjani/deluminator/main/deluminator.sh -o deluminator.sh
chmod +x deluminator.sh
./deluminator.sh
```

### Windows (PowerShell)

```powershell
Invoke-WebRequest -Uri "https://raw.githubusercontent.com/siamak-zanjani/deluminator/main/deluminator.ps1" -OutFile deluminator.ps1
.\deluminator.ps1
```

Or clone the repo:

```bash
git clone https://github.com/siamak-zanjani/deluminator.git
cd deluminator
# Linux/macOS:
./deluminator.sh
# Windows:
.\deluminator.ps1
```

That's it. The wizard handles everything interactively.

---

## The 7 Phases

```
Phase 1  Preflight         Check/install OpenCode (winget, brew, or curl)
Phase 2  Authentication    Guide through provider auth (OpenCode Zen + optional others)
Phase 3  Discovery         Scan all available models from your authenticated providers
Phase 4  AI Generation     Use a free model to generate an optimal agent config
Phase 5  Presentation      Show the proposed config in a readable table
Phase 6  Approval          Review, edit, regenerate with instructions, or approve
Phase 7  Apply             Back up existing config, smart-merge, write UTF-8 no-BOM
```

### Phase 1: Preflight

Checks if `opencode` is on PATH. If not, offers to install:
- **Windows:** `winget install SST.opencode`
- **macOS:** Homebrew or curl
- **Linux:** `curl -fsSL https://opencode.ai/install | bash`

### Phase 2: Authentication

- Runs `opencode auth list` to show connected providers
- If OpenCode Zen (free) isn't authenticated, launches `opencode auth login`
- Offers to add: Google, OpenAI, Anthropic, Perplexity, GitHub Copilot

### Phase 3: Model Discovery

Runs `opencode models --verbose`, parses, deduplicates, and displays:

```
Provider             Models Found
----------------------------------------
github-copilot       25
opencode             7
ai-sdk               4
ai                   1
----------------------------------------
Total                37
```

### Phase 4: AI Configuration Generation

Sends your full model list to a free AI model with strict cost-tier rules:

| Tier | Cost | Agents | Example Models |
|------|------|--------|----------------|
| **FREE** | `[FREE]` | build, plan, explore | `github-copilot/gpt-5-mini`, `gpt-4.1` |
| **Budget** | `[$]` | general, code-review, debug, large-context | gemini flash, haiku, grok-code-fast |
| **Mid** | `[$$]` | build-pro | `claude-sonnet-4`, `gemini-3-pro` |
| **Premium** | `[$$$]` | architect, deep-reason | `claude-opus-4.6`, `claude-sonnet-4.6`, `gpt-5.4` |
| **Web** | varies | research (auto-added if Perplexity available) | `perplexity/sonar-*` |

Falls back to `opencode/gpt-5-nano` if primary model times out, then to a **bundled template** if all AI attempts fail.

### Phase 5: Presentation

```
==============================================================
 DELUMINATOR - Proposed Agent Configuration
==============================================================

Primary Agents (Tab to switch):
  AGENT            MODEL                                      COST
  ---------------------------------------------------------------
  build            github-copilot/gpt-5-mini                  [FREE]
  plan             github-copilot/gpt-5-mini                  [FREE]
  build-pro        github-copilot/claude-sonnet-4             [$$]

Subagents (auto-invoked or @mention):
  AGENT            MODEL                                      COST
  ---------------------------------------------------------------
  explore          github-copilot/gpt-4.1                     [FREE]
  general          github-copilot/gemini-3-flash-preview      [$]
  code-review      github-copilot/grok-code-fast-1            [$]
  debug            github-copilot/gpt-5-mini                  [FREE]
  architect        github-copilot/claude-sonnet-4.6           [$$$]
  large-context    github-copilot/gemini-3-flash-preview      [$]
  deep-reason      github-copilot/claude-opus-4.6             [$$$]

Summary: 10 agents total
  [FREE] 4  |  [$] 3  |  [$$] 1  |  [$$$] 2
==============================================================
```

### Phase 6: Review and Approve

| Key | Action |
|-----|--------|
| **A** | Apply the configuration |
| **E** | Open the JSON in your editor (`$EDITOR` / VS Code / nano / notepad) |
| **R** | Regenerate with natural language (e.g. "use only GitHub Copilot models", "prefer cheaper models") |
| **V** | View the raw JSON |
| **Q** | Quit without changes |

Multiple Edit/Regenerate cycles are supported before applying.

### Phase 7: Apply

1. Creates `~/.config/opencode/` if needed
2. Backs up existing config: `opencode.json.backup.20260402-140219`
3. **Smart merge** -- preserves your `theme`, `mcpServers`, and other settings; replaces only the `agent` block
4. Writes UTF-8 no-BOM for OpenCode compatibility
5. Verifies the written config parses and loads correctly

---

## Generated Agents

After running Deluminator, you get these agents inside OpenCode:

| Agent | Role | Mode | Use |
|-------|------|------|-----|
| `build` | Default coding agent | Primary (Tab) | Day-to-day coding |
| `plan` | Read-only analysis | Primary (Tab) | Architecture analysis, planning |
| `build-pro` | Premium coding | Primary (Tab) | Complex features, production code |
| `explore` | Codebase search | Subagent (`@explore`) | Find files, definitions, patterns |
| `general` | Multi-step tasks | Subagent (`@general`) | Research + execution |
| `code-review` | Code quality review | Subagent (`@code-review`) | Bug/security/style review (read-only) |
| `debug` | Bug identification | Subagent (`@debug`) | Root cause analysis, minimal fixes |
| `architect` | System design | Subagent (`@architect`) | Architecture, trade-offs, roadmaps |
| `large-context` | Multi-file analysis | Subagent (`@large-context`) | Cross-file deps, dead code, patterns |
| `deep-reason` | Complex reasoning | Subagent (`@deep-reason`) | Algorithms, proofs, hard debugging |
| `research`* | Web research | Subagent (`@research`) | Docs, libraries, version checks |

*\* `research` is auto-added only when a Perplexity model is available.*

Read-only agents (`plan`, `code-review`, `research`) are configured with `"permission": {"edit": "deny", "bash": "deny", "webfetch": "allow"}` so they cannot modify files.

---

## Command-Line Flags

| Flag | PowerShell | Bash | Description |
|------|-----------|------|-------------|
| Skip install | `-SkipInstall` | `--skip-install` | Skip OpenCode installation check |
| Skip auth | `-SkipAuth` | `--skip-auth` | Skip authentication phase |
| Quiet | `-Quiet` | `--quiet` | Suppress non-essential output |

```bash
# Examples
./deluminator.sh --skip-install --skip-auth    # Jump straight to discovery
.\deluminator.ps1 -SkipInstall                 # Skip install check on Windows
```

---

## Dependencies

| Tool | Required? | Used For |
|------|-----------|----------|
| `opencode` | Yes | Everything (Phase 1 installs it if missing) |
| `jq` | Recommended | JSON parsing, smart merge (bash script) |
| `perl` or `python3` | One of them | JSON extraction from AI response (bash) |
| `winget` | Windows only | Installing OpenCode |

The PowerShell script has **no external dependencies** beyond PowerShell 5.1+.

---

## Fallback Behavior

If AI generation fails entirely (no internet, model unavailable, malformed response), Deluminator falls back to a **bundled template** with your discovered models slotted in by heuristic pattern matching:

| Category | Pattern | Assigned To |
|----------|---------|-------------|
| Free | `opencode/*`, `github-copilot/gpt-5-mini` | build, plan, explore |
| Budget | `*flash*`, `*haiku*`, `*grok*`, `*mini*` | general, code-review, debug, large-context |
| Mid | `*sonnet*` (not 4.6), `*pro*`, `*codex*` | build-pro |
| Premium | `*opus*`, `*sonnet-4.6*`, `*gpt-5.4*`, `*o3*` | architect, deep-reason |
| Web | `perplexity/*` | research (auto-added) |

---

## How It Works Under the Hood

1. **Discovery** calls `opencode models --verbose` and parses `provider/model-name` patterns
2. **AI Generation** sends the full model list as context to `opencode run --model opencode/qwen3.6-plus-free` with a structured prompt containing cost-tier rules
3. **Post-processing** (`fix_tools_format`) catches any deprecated `"tools"` arrays the AI might generate and either removes them (empty) or converts them to proper `"permission"` objects
4. **Smart merge** uses `jq` (bash) or `ConvertFrom-Json` (PowerShell) to overlay the new `agent` block onto the existing config, preserving everything else

---

## Files

| File | Description |
|------|-------------|
| `deluminator.sh` | Bash wizard for Linux / macOS / WSL |
| `deluminator.ps1` | PowerShell wizard for Windows (PS 5.1+ compatible) |
| `README.md` | This file |
| `README-deluminator.md` | Extended technical documentation |

---

## Related

- **[OpenCode](https://opencode.ai)** -- The AI coding assistant Deluminator configures
- **[OpenCode Docs: Agents](https://opencode.ai/docs/agents/)** -- Official agent configuration reference
- **[Opencode-Multi-Agent](https://github.com/siamak-zanjani/Opencode-Multi-Agent)** -- Pre-built static agent configurations (GitHub Copilot & multi-provider)

---

## License

MIT
