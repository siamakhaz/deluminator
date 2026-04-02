# Deluminator - OpenCode Auto-Configuration Wizard

An interactive wizard that automatically discovers your available LLM models,
uses AI to generate an optimal OpenCode agent configuration, and applies it
with your approval.

> For the static pre-built configurations, see [README.md](README.md) (GitHub
> Copilot) or [README-multi-provider.md](README-multi-provider.md) (multi-provider).

---

## What It Does

Deluminator walks you through 7 phases:

```
Phase 1  Preflight        Check/install OpenCode
Phase 2  Authentication   Guide through provider auth (OpenCode Zen + optional others)
Phase 3  Discovery        Scan all available models from your authenticated providers
Phase 4  AI Generation    Use a free model to generate an optimal agent config
Phase 5  Presentation     Show the proposed config in a readable table
Phase 6  Approval         Review, edit, regenerate, or approve
Phase 7  Apply            Back up existing config, smart-merge, write
```

---

## Quick Start

**Windows (PowerShell):**

```powershell
.\deluminator.ps1
```

**Linux / macOS / WSL:**

```bash
chmod +x deluminator.sh
./deluminator.sh
```

That's it. The wizard handles everything interactively.

---

## What Happens at Each Phase

### Phase 1: Preflight

- Checks if `opencode` is on PATH
- If not installed, offers to install it:
  - Windows: `winget install SST.opencode`
  - macOS: Homebrew or curl
  - Linux: `curl -fsSL https://opencode.ai/install | bash`

### Phase 2: Authentication

- Runs `opencode auth list` to show which providers are already connected
- If OpenCode Zen (free) is not authenticated, launches `opencode auth login`
- Offers to add more providers: Google, OpenAI, Anthropic, Perplexity, GitHub Copilot
- Shows final auth summary

### Phase 3: Model Discovery

- Runs `opencode models --verbose` to discover all available models
- Parses and deduplicates the model list
- Displays a provider summary table:

```
Provider             Models Found
----------------------------------------
github-copilot       12
google               6
opencode             4
openai               5
perplexity           2
----------------------------------------
Total                29
```

### Phase 4: AI Configuration Generation

- Sends the full model list to `opencode/qwen3.6-plus-free` (free model)
- The AI generates an optimal agent config following cost-tier rules:
  - **FREE tier**: build, plan, explore
  - **Budget tier**: general, code-review, debug, large-context
  - **Mid tier**: build-pro, architect
  - **Premium tier**: deep-reason
  - **Web research**: research (if Perplexity is available)
- Falls back to `opencode/gpt-5-nano` if the primary model fails
- If all AI attempts fail, uses a **bundled fallback template** with your discovered models slotted in by heuristic matching

### Phase 5: Presentation

Displays the proposed configuration as a formatted table:

```
==============================================================
 DELUMINATOR - Proposed Agent Configuration
==============================================================

Primary Agents (Tab to switch):
  AGENT            MODEL                                      COST
  ---------------------------------------------------------------
  build            opencode/qwen3.6-plus-free                 [FREE]
  plan             opencode/qwen3.6-plus-free                 [FREE]
  build-pro        openai/gpt-5.3-codex                       [$$]

Subagents (auto-invoked or @mention):
  AGENT            MODEL                                      COST
  ---------------------------------------------------------------
  explore          opencode/gpt-5-nano                        [FREE]
  general          google/gemini-2.5-flash                    [$]
  code-review      google/gemini-3-flash-preview              [$]
  ...

Summary: 11 agents total
  [FREE] 3  |  [$] 5  |  [$$] 2  |  [$$$] 1
==============================================================
```

### Phase 6: Review and Approve

Interactive menu:

| Key | Action |
|-----|--------|
| **A** | Apply the configuration |
| **E** | Open the JSON in your text editor (`$EDITOR`, VS Code, notepad, nano) |
| **R** | Regenerate with a natural-language instruction (e.g. "make it cheaper", "prefer Google models") |
| **V** | View the raw JSON |
| **Q** | Quit without changes |

You can go through multiple Edit/Regenerate cycles before applying.

### Phase 7: Apply

- Creates `~/.config/opencode/opencode.json` directory if needed
- Backs up existing config with timestamp: `opencode.json.backup.20260402-153045`
- **Smart merge**: preserves your existing `theme`, `tools`, `mcpServers` -- only replaces the `agent` block
- Writes UTF-8 (no BOM) for OpenCode compatibility
- Verifies the written config parses correctly

---

## Flags

| Flag | PowerShell | Bash | Description |
|------|-----------|------|-------------|
| Skip install | `-SkipInstall` | `--skip-install` | Skip OpenCode installation check |
| Skip auth | `-SkipAuth` | `--skip-auth` | Skip authentication phase |
| Quiet | `-Quiet` | `--quiet` | Suppress non-essential output |

---

## Fallback Behavior

If the AI generation fails (no internet, model unavailable, malformed response), the wizard falls back to a **bundled template** embedded in the script. The template defines all 10 standard agents and fills in models using heuristic matching:

| Category | Matching Pattern | Assigned To |
|----------|-----------------|-------------|
| Free | `opencode/*`, `github-copilot/gpt-5-mini` | build, plan, explore |
| Budget | `*flash*`, `*haiku*`, `*grok*`, `*mini*` | general, code-review, debug, large-context |
| Mid-tier | `*sonnet*`, `*pro*`, `*codex*` | build-pro, architect |
| Premium | `*opus*`, `*gpt-5.2*`, `*o3*` | deep-reason |
| Web | `perplexity/*` | research (auto-added) |

---

## Dependencies

| Tool | Required? | Used For |
|------|-----------|----------|
| `opencode` | Yes | Everything (installed by Phase 1 if missing) |
| `jq` | Recommended | JSON parsing, smart merge, display formatting (bash script) |
| `perl` or `python3` | One of them | JSON extraction from AI response (bash script) |
| `winget` | Windows only | Installing OpenCode on Windows |

The PowerShell script has no external dependencies beyond PowerShell 5.1+.

---

## How It Compares to the Static Configs

| | Static configs | Deluminator |
|---|---|---|
| **Setup** | Copy a pre-built JSON file | Interactive wizard |
| **Model selection** | Hardcoded model names | Auto-discovers YOUR available models |
| **Customization** | Edit JSON manually | AI generates + you can iterate with natural language |
| **Provider support** | One config per provider set | Works with any combination of providers |
| **Best for** | Quick start, known setup | First-time setup, exploring models, switching providers |

---

## Files

| File | Description |
|------|-------------|
| `deluminator.ps1` | Windows PowerShell wizard (PS 5.1+ compatible) |
| `deluminator.sh` | Linux/macOS/WSL bash wizard |
| `README-deluminator.md` | This documentation |
