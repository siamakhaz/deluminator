#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# Deluminator - OpenCode Auto-Configuration Wizard
#
# Full onboarding wizard that installs OpenCode, guides provider auth,
# discovers available models, uses AI to generate an optimal agent
# configuration, and applies it with user approval.
#
# Usage:  chmod +x deluminator.sh && ./deluminator.sh
# Flags:  --skip-install   Skip OpenCode installation check
#         --skip-auth      Skip authentication phase
#         --quiet          Suppress non-essential output
# ─────────────────────────────────────────────────────────────────────────────

set -euo pipefail

# ─────────────────────────────────────────────────────────────────────────────
# CONSTANTS
# ─────────────────────────────────────────────────────────────────────────────

SCRIPT_VERSION="1.0.0"
AI_MODEL="opencode/qwen3.6-plus-free"
AI_FALLBACK="opencode/gpt-5-nano"

SKIP_INSTALL=false
SKIP_AUTH=false
QUIET=false

# Parse flags
for arg in "$@"; do
    case "$arg" in
        --skip-install) SKIP_INSTALL=true ;;
        --skip-auth)    SKIP_AUTH=true ;;
        --quiet)        QUIET=true ;;
        --help|-h)
            echo "Usage: ./deluminator.sh [--skip-install] [--skip-auth] [--quiet]"
            exit 0
            ;;
    esac
done

# ─────────────────────────────────────────────────────────────────────────────
# COLORS & HELPERS
# ─────────────────────────────────────────────────────────────────────────────

if [ -t 1 ]; then
    C_CYAN='\033[0;36m'
    C_YELLOW='\033[0;33m'
    C_GREEN='\033[0;32m'
    C_RED='\033[0;31m'
    C_GRAY='\033[0;90m'
    C_WHITE='\033[0;97m'
    C_DYELLOW='\033[0;33m'
    C_DGRAY='\033[0;90m'
    C_RESET='\033[0m'
else
    C_CYAN='' C_YELLOW='' C_GREEN='' C_RED='' C_GRAY=''
    C_WHITE='' C_DYELLOW='' C_DGRAY='' C_RESET=''
fi

banner() {
    echo ""
    echo -e "${C_CYAN}    +==============================================================+"
    echo -e "    |                                                              |"
    echo -e "    |              DELUMINATOR  v${SCRIPT_VERSION}                          |"
    echo -e "    |              OpenCode Auto-Configuration Wizard              |"
    echo -e "    |                                                              |"
    echo -e "    +==============================================================${C_RESET}"
    echo ""
}

phase() {
    echo ""
    echo -e "${C_YELLOW}  -- Phase $1/7: $2 --${C_RESET}"
    echo ""
}

step()  { echo -e "${C_WHITE}  -> $1${C_RESET}"; }
ok()    { echo -e "${C_GREEN}  [OK] $1${C_RESET}"; }
warn()  { echo -e "${C_DYELLOW}  [!!] $1${C_RESET}"; }
err()   { echo -e "${C_RED}  [ERR] $1${C_RESET}"; }
info()  { echo -e "${C_GRAY}  $1${C_RESET}"; }

prompt_yn() {
    local question="$1"
    local default="${2:-y}"
    local hint
    if [ "$default" = "y" ]; then hint="[Y/n]"; else hint="[y/N]"; fi
    echo -n -e "  ${question} ${hint} "
    read -r answer
    answer="${answer:-$default}"
    case "$answer" in
        [Yy]*) return 0 ;;
        *)     return 1 ;;
    esac
}

prompt_choice() {
    local question="$1"
    shift
    local choices=("$@")
    local count=${#choices[@]}

    echo ""
    echo -e "  ${C_YELLOW}${question}${C_RESET}"
    echo ""
    for i in "${!choices[@]}"; do
        local num=$((i + 1))
        echo -e "    [${num}]  ${choices[$i]}"
    done
    echo ""
    echo -n "  Choice [default: 1]: "
    read -r answer
    answer="${answer:-1}"
    local idx=$((answer - 1))
    if [ "$idx" -lt 0 ] || [ "$idx" -ge "$count" ]; then
        idx=0
    fi
    echo "$idx"
}

# ─────────────────────────────────────────────────────────────────────────────
# CONFIG PATHS
# ─────────────────────────────────────────────────────────────────────────────

get_config_dir() {
    if [ -n "${OPENCODE_CONFIG_DIR:-}" ]; then
        echo "$OPENCODE_CONFIG_DIR"
    elif [ -n "${XDG_CONFIG_HOME:-}" ]; then
        echo "${XDG_CONFIG_HOME}/opencode"
    else
        echo "${HOME}/.config/opencode"
    fi
}

get_config_path() {
    echo "$(get_config_dir)/opencode.json"
}

# ─────────────────────────────────────────────────────────────────────────────
# BUNDLED FALLBACK TEMPLATE
# ─────────────────────────────────────────────────────────────────────────────

get_fallback_template() {
    cat << 'TEMPLATE_EOF'
{
  "theme": {
    "primary": "#4FC3F7",
    "secondary": "#81C784",
    "border": "#616161",
    "muted": "#9E9E9E"
  },
  "agent": {
    "build": {
      "model": "PLACEHOLDER_BUILD",
      "description": "Default coding agent (FREE tier)",
      "prompt": "You are a senior full-stack developer. Write clean, production-ready code. Prefer editing existing files over creating new ones. Keep responses concise and focused."
    },
    "plan": {
      "model": "PLACEHOLDER_PLAN",
      "description": "Read-only analysis and planning (FREE tier)",
      "prompt": "You are a senior technical analyst. Analyze code, explain architecture, and create implementation plans. You MUST NOT modify any files -- analysis only.",
      "permission": {
        "edit": "deny",
        "bash": "deny",
        "webfetch": "allow"
      }
    },
    "build-pro": {
      "model": "PLACEHOLDER_BUILDPRO",
      "description": "Premium coding agent for complex tasks",
      "prompt": "You are an elite software engineer. Produce production-grade code with comprehensive error handling, tests, and documentation. Think carefully before writing."
    },
    "explore": {
      "model": "PLACEHOLDER_EXPLORE",
      "description": "Fast codebase exploration (FREE tier)",
      "mode": "subagent",
      "prompt": "You are a codebase exploration specialist. Search files, find definitions, trace imports, and map project structure quickly and accurately."
    },
    "general": {
      "model": "PLACEHOLDER_GENERAL",
      "description": "Multi-step research and execution",
      "mode": "subagent",
      "prompt": "You are a general-purpose research and execution agent. Handle multi-step tasks including web research, file analysis, and code generation."
    },
    "code-review": {
      "model": "PLACEHOLDER_CODEREVIEW",
      "description": "Code quality review (read-only)",
      "mode": "subagent",
      "prompt": "You are a senior code reviewer. Analyze code for bugs, security vulnerabilities, performance issues, and style violations. Provide actionable feedback. You MUST NOT modify files.",
      "permission": {
        "edit": "deny",
        "bash": "deny",
        "webfetch": "allow"
      }
    },
    "debug": {
      "model": "PLACEHOLDER_DEBUG",
      "description": "Fast bug identification and fixes",
      "mode": "subagent",
      "prompt": "You are a debugging specialist. Identify root causes quickly using logs, stack traces, and code analysis. Propose minimal targeted fixes and verify with tests."
    },
    "architect": {
      "model": "PLACEHOLDER_ARCHITECT",
      "description": "System design and architecture",
      "mode": "subagent",
      "prompt": "You are a software architect. Design scalable systems, evaluate trade-offs between approaches, create clear diagrams and implementation roadmaps."
    },
    "large-context": {
      "model": "PLACEHOLDER_LARGECONTEXT",
      "description": "Multi-file analysis with large context window",
      "mode": "subagent",
      "prompt": "You are a large-scale code analyst. Analyze entire codebases, trace cross-file dependencies, find dead code, and identify architectural patterns across many files simultaneously."
    },
    "deep-reason": {
      "model": "PLACEHOLDER_DEEPREASON",
      "description": "Complex reasoning -- use sparingly, highest cost",
      "mode": "subagent",
      "prompt": "You are an expert reasoner for the hardest problems. Tackle complex algorithms, formal correctness proofs, subtle race conditions, and intricate debugging. Think step by step."
    }
  }
}
TEMPLATE_EOF
}

# ─────────────────────────────────────────────────────────────────────────────
# PHASE 1: PREFLIGHT
# ─────────────────────────────────────────────────────────────────────────────

do_preflight() {
    phase 1 "Preflight"

    if $SKIP_INSTALL; then
        info "Skipping install check (--skip-install)"
    fi

    if command -v opencode &>/dev/null; then
        local version
        version=$(opencode version 2>/dev/null | head -n1 || echo "(unknown version)")
        ok "OpenCode found: ${version}"
        return 0
    fi

    if $SKIP_INSTALL; then
        err "OpenCode is not installed and --skip-install was specified."
        info "Install manually: curl -fsSL https://opencode.ai/install | bash"
        return 1
    fi

    warn "OpenCode is not installed."
    if prompt_yn "Install OpenCode now?" "y"; then
        step "Installing OpenCode..."

        if [[ "$OSTYPE" == "darwin"* ]]; then
            # macOS
            if command -v brew &>/dev/null; then
                step "Installing via Homebrew..."
                brew install sst/tap/opencode 2>&1 | while read -r line; do info "  $line"; done
            else
                step "Installing via curl..."
                curl -fsSL https://opencode.ai/install | bash 2>&1 | while read -r line; do info "  $line"; done
            fi
        else
            # Linux / WSL
            step "Installing via curl..."
            curl -fsSL https://opencode.ai/install | bash 2>&1 | while read -r line; do info "  $line"; done
        fi

        # Refresh PATH -- the installer may have updated .bashrc, .profile, etc.
        # Source shell config files to pick up the new PATH entry
        for rc_file in "$HOME/.bashrc" "$HOME/.bash_profile" "$HOME/.profile" "$HOME/.zshrc"; do
            if [ -f "$rc_file" ]; then
                # shellcheck disable=SC1090
                source "$rc_file" 2>/dev/null || true
            fi
        done

        # Also check common install locations explicitly
        for bin_dir in "$HOME/.opencode/bin" "$HOME/.local/bin" "$HOME/bin" "/usr/local/bin" "$HOME/.opencode"; do
            if [ -x "$bin_dir/opencode" ]; then
                export PATH="$bin_dir:$PATH"
                break
            fi
        done
        hash -r 2>/dev/null || true

        if command -v opencode &>/dev/null; then
            local version
            version=$(opencode version 2>/dev/null | head -n1 || echo "(installed)")
            ok "OpenCode installed: ${version}"
            return 0
        else
            # Last resort: try to find it anywhere under HOME
            local found_bin=""
            found_bin=$(find "$HOME" -maxdepth 4 -name "opencode" -type f -perm -u+x 2>/dev/null | head -n1)
            if [ -n "$found_bin" ]; then
                local found_dir
                found_dir=$(dirname "$found_bin")
                export PATH="$found_dir:$PATH"
                hash -r 2>/dev/null || true
                ok "OpenCode found at: $found_bin"
                info "Added $found_dir to PATH for this session."
                info "Restart your shell to make it permanent, or add to your .bashrc:"
                info "  export PATH=\"$found_dir:\$PATH\""
                return 0
            fi

            err "Installation completed but 'opencode' not found on PATH."
            info "Try: source ~/.bashrc && ./deluminator.sh"
            return 1
        fi
    else
        err "OpenCode is required. Exiting."
        return 1
    fi
}

# ─────────────────────────────────────────────────────────────────────────────
# PHASE 2: AUTH ONBOARDING
# ─────────────────────────────────────────────────────────────────────────────

get_auth_providers() {
    opencode auth list 2>&1 || echo ""
}

do_auth_onboarding() {
    phase 2 "Authentication"

    if $SKIP_AUTH; then
        info "Skipping auth check (--skip-auth)"
        return 0
    fi

    step "Checking authenticated providers..."
    local auth_output
    auth_output=$(get_auth_providers)

    if [ -z "$auth_output" ]; then
        info "No providers authenticated yet."
    else
        info "Current auth status:"
        echo ""
        echo "$auth_output" | while read -r line; do
            echo -e "    ${C_GRAY}${line}${C_RESET}"
        done
        echo ""
    fi

    # Check for opencode provider
    local has_opencode=false
    if echo "$auth_output" | grep -qi "opencode"; then
        has_opencode=true
    fi

    if ! $has_opencode; then
        warn "OpenCode Zen provider is not authenticated."
        info "The wizard needs OpenCode Zen (free) to generate configurations."
        echo ""
        step "Launching 'opencode auth login' -- please select OpenCode as the provider."
        echo ""

        opencode auth login || true
        sleep 2

        auth_output=$(get_auth_providers)
        if echo "$auth_output" | grep -qi "opencode"; then
            ok "OpenCode Zen authenticated."
        else
            warn "OpenCode Zen still not detected. Will use fallback templates if AI fails."
        fi
    else
        ok "OpenCode Zen is authenticated."
    fi

    # Offer more providers
    if prompt_yn "Would you like to add more providers (Google, OpenAI, Anthropic, Perplexity, GitHub Copilot)?" "n"; then
        local add_more=true
        while $add_more; do
            local providers=(
                "Google (Gemini models)"
                "OpenAI (GPT models)"
                "Anthropic (Claude models)"
                "Perplexity (Sonar -- web-connected)"
                "GitHub Copilot (bundled models)"
                "Done -- no more providers"
            )
            local choice
            choice=$(prompt_choice "Select a provider to authenticate:" "${providers[@]}")
            if [ "$choice" -eq 5 ]; then
                break
            fi
            echo ""
            step "Launching 'opencode auth login' -- please select the matching provider."
            echo ""
            opencode auth login || true
            sleep 2
            if ! prompt_yn "Add another provider?" "n"; then
                add_more=false
            fi
        done
    fi

    # Final summary
    echo ""
    step "Final authentication status:"
    auth_output=$(get_auth_providers)
    if [ -n "$auth_output" ]; then
        echo ""
        echo "$auth_output" | while read -r line; do
            echo -e "    ${C_GRAY}${line}${C_RESET}"
        done
        echo ""
    fi
    ok "Authentication phase complete."
    return 0
}

# ─────────────────────────────────────────────────────────────────────────────
# PHASE 3: MODEL DISCOVERY
# ─────────────────────────────────────────────────────────────────────────────

# Global arrays for discovered data
DISCOVERED_MODELS=()
DISCOVERED_RAW=""

do_model_discovery() {
    phase 3 "Model Discovery"

    step "Refreshing model cache..."
    opencode models --refresh &>/dev/null || warn "Could not refresh model cache."

    step "Discovering available models..."
    local raw_output=""
    raw_output=$(opencode models --verbose 2>&1) || {
        warn "'opencode models --verbose' failed, trying without --verbose..."
        raw_output=$(opencode models 2>&1) || {
            err "Failed to discover models."
            return 1
        }
    }

    DISCOVERED_RAW="$raw_output"

    if [ -z "$raw_output" ]; then
        err "No models discovered. Check your provider authentication."
        return 1
    fi

    # Parse provider/model patterns
    DISCOVERED_MODELS=()
    declare -A provider_counts 2>/dev/null || true
    local _provider_list=""

    while IFS= read -r line; do
        if [[ "$line" =~ ([a-zA-Z0-9_-]+)/([a-zA-Z0-9._-]+) ]]; then
            local provider="${BASH_REMATCH[1]}"
            local model_name="${BASH_REMATCH[2]}"
            local full_name="${provider}/${model_name}"

            # Deduplicate
            local is_dup=false
            for existing in "${DISCOVERED_MODELS[@]:-}"; do
                if [ "$existing" = "$full_name" ]; then
                    is_dup=true
                    break
                fi
            done

            if ! $is_dup; then
                DISCOVERED_MODELS+=("$full_name")
                _provider_list="${_provider_list}${provider}\n"
            fi
        fi
    done <<< "$raw_output"

    local total=${#DISCOVERED_MODELS[@]}
    local unique_providers
    unique_providers=$(echo -e "$_provider_list" | sort -u | grep -c '.' || echo "0")

    ok "Discovered ${total} models from ${unique_providers} provider(s)."
    echo ""

    # Summary table
    echo -e "    ${C_CYAN}Provider             Models Found${C_RESET}"
    echo -e "    ${C_DGRAY}----------------------------------------${C_RESET}"
    echo -e "$_provider_list" | sort -u | while read -r p; do
        [ -z "$p" ] && continue
        local count=0
        for m in "${DISCOVERED_MODELS[@]}"; do
            if [[ "$m" == "${p}/"* ]]; then
                count=$((count + 1))
            fi
        done
        printf "    ${C_WHITE}%-20s %s${C_RESET}\n" "$p" "$count"
    done
    echo -e "    ${C_DGRAY}----------------------------------------${C_RESET}"
    printf "    ${C_CYAN}%-20s %s${C_RESET}\n" "Total" "$total"
    echo ""
}

# ─────────────────────────────────────────────────────────────────────────────
# PHASE 4: AI GENERATION
# ─────────────────────────────────────────────────────────────────────────────

build_ai_prompt() {
    local model_list="$1"
    cat << PROMPT_EOF
You are an OpenCode configuration generator. Create an optimal opencode.json agent configuration using ONLY the available models listed below.

AVAILABLE MODELS (discovered on this system):
${model_list}

RULES:
1. Create exactly these agents: build, plan, build-pro, explore, general, code-review, debug, architect, large-context, deep-reason
2. If any perplexity model is in the list, also create a "research" agent using it
3. ONLY use models from the AVAILABLE MODELS list above -- never invent model names
4. Cost strategy (IMPORTANT -- follow this strictly):
   - build, plan, explore: FREE tier -- prefer github-copilot/ free models (gpt-5-mini, gpt-4.1, gpt-4.1-mini) over opencode/ models
   - general, code-review, debug: budget [$] -- gemini flash, haiku, grok-code-fast, gpt-5.1-codex-mini
   - large-context: budget [$] -- prefer gemini-3-flash-preview (1M token context window)
   - build-pro: mid [$$] -- claude-sonnet-4, gemini-3-pro-preview, gpt-5.3
   - architect: premium [$$-$$$] -- claude-sonnet-4.6, gemini-3-pro-preview, or best available
   - deep-reason: MUST be the most expensive/capable model available [$$$] -- prefer claude-opus-4.6, then gpt-5.4, then o3, then claude-sonnet-4.6
   - research: perplexity model if available
5. plan and code-review agents must be read-only. Add: "permission": {"edit": "deny", "bash": "deny", "webfetch": "allow"}
6. explore, general, code-review, debug, architect, large-context, deep-reason, and research must have: "mode": "subagent"
7. build, plan, build-pro must NOT have "mode" set
8. For large-context, prefer models known for large context windows (gemini flash = 1M tokens)
9. NEVER use a "tools" key with an array value. Tool restrictions use the "permission" key with an object value.

OUTPUT: Return ONLY valid JSON -- no markdown fences, no commentary, no explanation. Structure:
{
  "theme": { "primary": "#4FC3F7", "secondary": "#81C784", "border": "#616161", "muted": "#9E9E9E" },
  "agent": {
    "agent-name": {
      "model": "provider/model-name",
      "description": "short description",
      "mode": "subagent (only for subagents)",
      "prompt": "system prompt for this agent",
      "permission": {"edit": "deny", "bash": "deny"} 
    }
  }
}
PROMPT_EOF
}

model_in_list() {
    local needle="$1"
    for m in "${DISCOVERED_MODELS[@]:-}"; do
        if [ "$m" = "$needle" ]; then
            return 0
        fi
    done
    return 1
}

resolve_fallback_placeholders() {
    local template="$1"

    # Categorize models
    local free_models=() cheap_models=() mid_models=() premium_models=()

    for m in "${DISCOVERED_MODELS[@]:-}"; do
        if [[ "$m" =~ ^opencode/ ]] || [[ "$m" =~ free ]] || [[ "$m" =~ ^github-copilot/(gpt-5-mini|gpt-4\.1|gpt-4\.1-mini)$ ]]; then
            free_models+=("$m")
        elif [[ "$m" =~ (opus|sonnet-4\.6|gpt-5\.4|gpt-5\.2|gpt-5[^.0-9]|o3-|o1-) ]]; then
            premium_models+=("$m")
        elif [[ "$m" =~ (sonnet|gemini.*pro|codex|gpt-5\.3) ]]; then
            mid_models+=("$m")
        elif [[ "$m" =~ (gemini.*flash|haiku|grok.*fast|mini|nano|small) ]] && [[ ! "$m" =~ ^opencode/ ]]; then
            cheap_models+=("$m")
        fi
    done

    local any_model="${DISCOVERED_MODELS[0]:-$AI_MODEL}"

    local free1="${free_models[0]:-$any_model}"
    local free2="${free_models[1]:-$free1}"
    local cheap1="${cheap_models[0]:-$free1}"
    local cheap2="${cheap_models[1]:-$cheap1}"
    local cheap3="${cheap_models[2]:-$cheap1}"
    local mid1="${mid_models[0]:-$cheap1}"
    local mid2="${mid_models[1]:-$mid1}"
    local premium="${premium_models[0]:-$mid1}"

    local result="$template"
    result="${result//PLACEHOLDER_BUILD/$free1}"
    result="${result//PLACEHOLDER_PLAN/$free1}"
    result="${result//PLACEHOLDER_BUILDPRO/$mid1}"
    result="${result//PLACEHOLDER_EXPLORE/$free2}"
    result="${result//PLACEHOLDER_GENERAL/$cheap1}"
    result="${result//PLACEHOLDER_CODEREVIEW/$cheap2}"
    result="${result//PLACEHOLDER_DEBUG/$cheap3}"
    result="${result//PLACEHOLDER_ARCHITECT/$mid2}"
    result="${result//PLACEHOLDER_LARGECONTEXT/$cheap1}"
    result="${result//PLACEHOLDER_DEEPREASON/$premium}"

    # Add research agent if perplexity available
    local perplexity_model=""
    for m in "${DISCOVERED_MODELS[@]:-}"; do
        if [[ "$m" =~ ^perplexity/ ]]; then
            perplexity_model="$m"
            break
        fi
    done

    if [ -n "$perplexity_model" ]; then
        # Inject research agent before the final closing braces
        local research_block
        research_block=$(cat << RESEARCH_EOF
,
    "research": {
      "model": "${perplexity_model}",
      "description": "Web-connected research (read-only)",
      "mode": "subagent",
      "prompt": "You are a web research specialist with real-time internet access. Look up documentation, find best practices, compare libraries, and verify version compatibility. Provide sources. You MUST NOT modify files.",
      "permission": {
        "edit": "deny",
        "bash": "deny",
        "webfetch": "allow"
      }
    }
RESEARCH_EOF
)
        # Insert before the last two closing braces
        # Find the last } } pattern and inject before it
        result=$(echo "$result" | sed '$ s/^  }$//')
        result=$(echo "$result" | sed '$ s/^}$//')
        result="${result}${research_block}
  }
}"
    fi

    echo "$result"
}

do_ai_generation() {
    phase 4 "AI Configuration Generation"

    local total=${#DISCOVERED_MODELS[@]}
    if [ "$total" -eq 0 ]; then
        warn "No models discovered. Using fallback template."
        GENERATED_CONFIG=$(resolve_fallback_placeholders "$(get_fallback_template)")
        ok "Fallback configuration built."
        return
    fi

    # Build model list
    local model_list=""
    for m in "${DISCOVERED_MODELS[@]}"; do
        model_list="${model_list}${m}\n"
    done
    model_list=$(echo -e "$model_list" | sort)

    local prompt
    prompt=$(build_ai_prompt "$model_list")

    # Write prompt to a temp file -- avoids shell arg length limits and
    # ensures opencode run receives the full prompt cleanly
    local prompt_file
    prompt_file=$(mktemp /tmp/deluminator-prompt-XXXXXX.txt)
    echo "$prompt" > "$prompt_file"

    # AI generation timeout (seconds)
    local AI_TIMEOUT=120

    # Try AI models
    local models_to_try=("$AI_MODEL" "$AI_FALLBACK")
    GENERATED_CONFIG=""

    for model in "${models_to_try[@]}"; do
        if ! model_in_list "$model"; then
            info "Suggester model $model not available, skipping..."
            continue
        fi

        step "Generating configuration using $model ..."
        info "(This may take 30-90 seconds. Timeout: ${AI_TIMEOUT}s)"

        local raw_result=""
        local ai_exit=0

        # We pass the prompt as a positional arg to 'opencode run'.
        # The prompt is read from the temp file to avoid shell quoting issues.
        local run_prompt
        run_prompt=$(cat "$prompt_file")

        # Run with timeout to prevent hanging forever
        # Method 1: use 'timeout' command (coreutils, available on most Linux)
        if command -v timeout &>/dev/null; then
            raw_result=$(timeout "${AI_TIMEOUT}s" opencode run --model "$model" "$run_prompt" 2>&1) || ai_exit=$?
            if [ "$ai_exit" -eq 124 ]; then
                warn "Timed out after ${AI_TIMEOUT}s with $model."
                continue
            fi
        else
            # Method 2: background process with manual timeout
            local result_file
            result_file=$(mktemp /tmp/deluminator-result-XXXXXX.txt)

            opencode run --model "$model" "$run_prompt" > "$result_file" 2>&1 &
            local ai_pid=$!

            # Wait with countdown
            local waited=0
            while kill -0 "$ai_pid" 2>/dev/null; do
                sleep 5
                waited=$((waited + 5))
                if [ "$waited" -ge "$AI_TIMEOUT" ]; then
                    kill "$ai_pid" 2>/dev/null || true
                    wait "$ai_pid" 2>/dev/null || true
                    warn "Timed out after ${AI_TIMEOUT}s with $model."
                    rm -f "$result_file"
                    continue 2  # continue outer for loop
                fi
                # Progress indicator
                printf "\r  ... %ds elapsed" "$waited" >&2
            done
            printf "\r                          \r" >&2
            wait "$ai_pid" 2>/dev/null || true

            raw_result=$(cat "$result_file" 2>/dev/null)
            rm -f "$result_file"
        fi

        if [ -z "$raw_result" ]; then
            warn "Empty response from $model."
            continue
        fi

        # Extract JSON containing "agent" key
        # Use perl for reliable multiline regex (more portable than grep -Pz)
        local candidate=""
        if command -v perl &>/dev/null; then
            candidate=$(echo "$raw_result" | perl -0777 -ne 'if (/(\{[\s\S]*"agent"\s*:\s*\{[\s\S]*\}[\s\S]*\})/) { print $1; }')
        elif command -v python3 &>/dev/null; then
            candidate=$(echo "$raw_result" | python3 -c "
import sys, re
text = sys.stdin.read()
m = re.search(r'\{[\s\S]*\"agent\"\s*:\s*\{[\s\S]*\}[\s\S]*\}', text)
if m: print(m.group(0))
" 2>/dev/null) || candidate=""
        else
            # Last resort: try to find JSON block with grep + sed
            candidate=$(echo "$raw_result" | sed -n '/{/,/^}/p' 2>/dev/null) || candidate=""
        fi

        if [ -z "$candidate" ]; then
            warn "Could not extract JSON from $model response."
            continue
        fi

        # Validate JSON
        if command -v jq &>/dev/null; then
            if echo "$candidate" | jq '.agent' &>/dev/null; then
                GENERATED_CONFIG="$candidate"
                ok "Configuration generated successfully with $model."
                break
            else
                warn "AI returned invalid JSON from $model."
            fi
        elif command -v python3 &>/dev/null; then
            if echo "$candidate" | python3 -c "import json,sys; d=json.load(sys.stdin); assert 'agent' in d" &>/dev/null; then
                GENERATED_CONFIG="$candidate"
                ok "Configuration generated successfully with $model."
                break
            else
                warn "AI returned invalid JSON from $model."
            fi
        else
            # No validator available, accept as-is
            GENERATED_CONFIG="$candidate"
            ok "Configuration generated with $model (JSON not validated -- no jq or python3)."
            break
        fi
    done

    # Clean up temp prompt file
    rm -f "$prompt_file"

    if [ -z "$GENERATED_CONFIG" ]; then
        warn "AI generation failed. Falling back to bundled template."
        step "Building configuration from template + discovered models..."
        GENERATED_CONFIG=$(resolve_fallback_placeholders "$(get_fallback_template)")
        fix_tools_format
        ok "Fallback configuration built."
    else
        # Post-process: fix "tools" arrays -> "permission" objects
        fix_tools_format
        # Validate model references
        validate_model_refs
    fi
}

fix_tools_format() {
    # OpenCode expects "permission": {"edit": "deny"} NOT "tools": ["read", "glob"]
    # Empty "tools": [] also causes errors -- must be removed entirely
    # If the AI generated "tools" arrays, convert or remove them
    if ! command -v jq &>/dev/null; then
        # Without jq, do a simple string replacement with perl
        if echo "$GENERATED_CONFIG" | grep -q '"tools"'; then
            warn "Detected 'tools' keys in config (deprecated). Removing..."
            # Remove any "tools": [...] entries (both empty and populated)
            GENERATED_CONFIG=$(echo "$GENERATED_CONFIG" | perl -0777 -pe 's/,?\s*"tools"\s*:\s*\[[^\]]*\]//g' 2>/dev/null) || true
            # Clean up any trailing commas before closing braces
            GENERATED_CONFIG=$(echo "$GENERATED_CONFIG" | perl -0777 -pe 's/,(\s*\})/$1/g' 2>/dev/null) || true
            ok "Removed deprecated 'tools' keys."
        fi
        return
    fi

    # With jq: check each agent for "tools" key
    local has_tools
    has_tools=$(echo "$GENERATED_CONFIG" | jq '[.agent | to_entries[] | select(.value.tools != null)] | length' 2>/dev/null) || return

    if [ "$has_tools" -gt 0 ]; then
        warn "Detected 'tools' keys in AI output (deprecated format). Converting/removing..."
        GENERATED_CONFIG=$(echo "$GENERATED_CONFIG" | jq '
            .agent |= with_entries(
                if .value.tools then
                    if (.value.tools | type) == "array" then
                        # Non-empty array with tool names -> convert to read-only permission
                        if (.value.tools | length) > 0 then
                            .value += {"permission": {"edit": "deny", "bash": "deny", "webfetch": "allow"}}
                        else
                            # Empty array [] -> just remove it (full permissions)
                            .
                        end
                        | del(.value.tools)
                    # If tools is an object with false values, convert to permission deny
                    elif (.value.tools | type) == "object" then
                        .value += {"permission": (
                            .value.tools | to_entries | map(
                                if .value == false then {(.key): "deny"}
                                elif .value == true then {(.key): "allow"}
                                else {(.key): .value}
                                end
                            ) | add // {}
                        )}
                        | del(.value.tools)
                    else . end
                else . end
            )
        ' 2>/dev/null) || warn "jq conversion failed, config may need manual review."
        ok "Converted/removed deprecated 'tools' keys."
    fi
}

validate_model_refs() {
    if ! command -v jq &>/dev/null; then return; fi

    local invalid=false
    local agent_models
    agent_models=$(echo "$GENERATED_CONFIG" | jq -r '.agent | to_entries[] | "\(.key)=\(.value.model)"' 2>/dev/null) || return

    while IFS='=' read -r agent_name agent_model; do
        [ -z "$agent_model" ] && continue
        if ! model_in_list "$agent_model"; then
            warn "Agent '$agent_name' references model '$agent_model' which was not discovered."
            invalid=true
        fi
    done <<< "$agent_models"

    if $invalid; then
        warn "Some models may not work. You can fix them in the Edit step."
    else
        ok "All model references validated against discovered models."
    fi
}

# ─────────────────────────────────────────────────────────────────────────────
# PHASE 5: PRESENTATION
# ─────────────────────────────────────────────────────────────────────────────

get_cost_tag() {
    local model="$1"
    [ -z "$model" ] && echo "[?]" && return

    if [[ "$model" =~ ^opencode/ ]] || [[ "$model" =~ free ]] || \
       [[ "$model" =~ ^github-copilot/(gpt-5-mini|gpt-4\.1|gpt-4\.1-mini)$ ]]; then
        echo "[FREE]"; return
    fi
    if [[ "$model" =~ (opus|sonnet-4\.6|gpt-5\.4|gpt-5\.2|o3|o1|gpt-5[^.0-9]) ]]; then
        echo "[\$\$\$]"; return
    fi
    if [[ "$model" =~ (sonnet|pro|codex|gpt-5\.3) ]]; then
        echo "[\$\$]"; return
    fi
    if [[ "$model" =~ (haiku|flash|grok|mini|nano|small|sonar) ]]; then
        echo "[\$]"; return
    fi
    echo "[\$]"
}

show_proposed_config() {
    # Phase 5 header only on first call
    echo ""
    echo -e "  ${C_CYAN}==============================================================${C_RESET}"
    echo -e "  ${C_CYAN} DELUMINATOR - Proposed Agent Configuration${C_RESET}"
    echo -e "  ${C_CYAN}==============================================================${C_RESET}"
    echo ""

    if ! command -v jq &>/dev/null; then
        # Without jq, just show raw JSON
        info "Install jq for a formatted display. Showing raw JSON:"
        echo ""
        echo "$GENERATED_CONFIG"
        echo ""
        return
    fi

    # Primary agents
    echo -e "  ${C_YELLOW}Primary Agents (Tab to switch):${C_RESET}"
    printf "    ${C_DGRAY}%-16s %-42s %s${C_RESET}\n" "AGENT" "MODEL" "COST"
    echo -e "    ${C_DGRAY}---------------------------------------------------------------${C_RESET}"

    local agents
    agents=$(echo "$GENERATED_CONFIG" | jq -r '.agent | to_entries[] | "\(.key)|\(.value.model // "")|\(.value.mode // "")"' 2>/dev/null) || {
        warn "Could not parse config for display."
        echo "$GENERATED_CONFIG"
        return
    }

    while IFS='|' read -r name model mode; do
        [ -z "$name" ] && continue
        if [ "$mode" != "subagent" ]; then
            local tag
            tag=$(get_cost_tag "$model")
            printf "    ${C_WHITE}%-16s %-42s %s${C_RESET}\n" "$name" "$model" "$tag"
        fi
    done <<< "$agents"

    echo ""
    echo -e "  ${C_YELLOW}Subagents (auto-invoked or @mention):${C_RESET}"
    printf "    ${C_DGRAY}%-16s %-42s %s${C_RESET}\n" "AGENT" "MODEL" "COST"
    echo -e "    ${C_DGRAY}---------------------------------------------------------------${C_RESET}"

    while IFS='|' read -r name model mode; do
        [ -z "$name" ] && continue
        if [ "$mode" = "subagent" ]; then
            local tag
            tag=$(get_cost_tag "$model")
            printf "    ${C_WHITE}%-16s %-42s %s${C_RESET}\n" "$name" "$model" "$tag"
        fi
    done <<< "$agents"

    # Count tiers
    local free_cnt=0 cheap_cnt=0 mid_cnt=0 prem_cnt=0 total_cnt=0
    while IFS='|' read -r name model mode; do
        [ -z "$name" ] && continue
        total_cnt=$((total_cnt + 1))
        local tag
        tag=$(get_cost_tag "$model")
        case "$tag" in
            "[FREE]") free_cnt=$((free_cnt + 1)) ;;
            '[$]')    cheap_cnt=$((cheap_cnt + 1)) ;;
            '[$$]')   mid_cnt=$((mid_cnt + 1)) ;;
            '[$$$]')  prem_cnt=$((prem_cnt + 1)) ;;
        esac
    done <<< "$agents"

    echo ""
    echo -e "  ${C_CYAN}Summary: ${total_cnt} agents total${C_RESET}"
    echo -e "  ${C_GRAY}  [FREE] ${free_cnt}  |  [\$] ${cheap_cnt}  |  [\$\$] ${mid_cnt}  |  [\$\$\$] ${prem_cnt}${C_RESET}"
    echo ""
    echo -e "  ${C_CYAN}==============================================================${C_RESET}"
    echo ""
}

# ─────────────────────────────────────────────────────────────────────────────
# PHASE 6: APPROVAL
# ─────────────────────────────────────────────────────────────────────────────

do_edit_config() {
    local tmpfile
    tmpfile=$(mktemp /tmp/deluminator-edit-XXXXXX.json)
    echo "$GENERATED_CONFIG" > "$tmpfile"

    local editor="${EDITOR:-${VISUAL:-}}"
    if [ -z "$editor" ]; then
        if command -v code &>/dev/null; then
            editor="code --wait"
        elif command -v nano &>/dev/null; then
            editor="nano"
        elif command -v vim &>/dev/null; then
            editor="vim"
        else
            editor="vi"
        fi
    fi

    step "Opening in $editor ..."
    info "Save and close the editor when done."
    $editor "$tmpfile"

    step "Reading edited file..."

    # Validate
    local edited
    edited=$(cat "$tmpfile")

    local valid=false
    if command -v jq &>/dev/null; then
        if echo "$edited" | jq '.agent' &>/dev/null; then
            valid=true
        fi
    elif command -v python3 &>/dev/null; then
        if echo "$edited" | python3 -c "import json,sys; d=json.load(sys.stdin); assert 'agent' in d" &>/dev/null; then
            valid=true
        fi
    else
        # No validator, accept
        valid=true
    fi

    if $valid; then
        ok "Edited configuration is valid JSON."
        GENERATED_CONFIG="$edited"
    else
        err "Edited file is not valid JSON."
        warn "Reverting to previous configuration."
    fi
    rm -f "$tmpfile"
}

do_regenerate() {
    local instruction="$1"

    local model_list=""
    for m in "${DISCOVERED_MODELS[@]}"; do
        model_list="${model_list}${m}\n"
    done
    model_list=$(echo -e "$model_list" | sort)

    local prompt
    prompt=$(cat << REGEN_EOF
You are an OpenCode configuration generator. Modify the configuration below based on the user's instruction.

AVAILABLE MODELS:
${model_list}

CURRENT CONFIGURATION:
${GENERATED_CONFIG}

USER INSTRUCTION: ${instruction}

RULES:
- ONLY use models from AVAILABLE MODELS
- Keep the same JSON structure with theme and agent blocks
- Subagents must have "mode": "subagent"
- Read-only agents (plan, code-review) must use "permission": {"edit": "deny", "bash": "deny", "webfetch": "allow"}
- NEVER use a "tools" key with an array value. Use "permission" objects instead.
- Cost hierarchy: build/plan/explore=FREE, general/code-review/debug/large-context=budget, build-pro=mid, architect=premium-mid, deep-reason=MOST EXPENSIVE (opus, gpt-5.4, sonnet-4.6)
- Prefer github-copilot/ models for free tier over opencode/ models

Return ONLY valid JSON. No markdown fences, no commentary.
REGEN_EOF
)

    local models_to_try=("$AI_MODEL" "$AI_FALLBACK")
    for model in "${models_to_try[@]}"; do
        if ! model_in_list "$model"; then continue; fi

        step "Regenerating with $model ..."
        info "(Timeout: 120s)"
        local raw_result=""
        if command -v timeout &>/dev/null; then
            raw_result=$(timeout 120s opencode run --model "$model" "$prompt" 2>&1) || {
                warn "Regeneration with $model failed or timed out."
                continue
            }
        else
            raw_result=$(opencode run --model "$model" "$prompt" 2>&1) || {
                warn "Regeneration with $model failed."
                continue
            }
        fi

        local candidate=""
        if command -v perl &>/dev/null; then
            candidate=$(echo "$raw_result" | perl -0777 -ne 'if (/(\{[\s\S]*"agent"\s*:\s*\{[\s\S]*\}[\s\S]*\})/) { print $1; }')
        elif command -v python3 &>/dev/null; then
            candidate=$(echo "$raw_result" | python3 -c "
import sys, re
text = sys.stdin.read()
m = re.search(r'\{[\s\S]*\"agent\"\s*:\s*\{[\s\S]*\}[\s\S]*\}', text)
if m: print(m.group(0))
" 2>/dev/null) || candidate=""
        fi

        if [ -n "$candidate" ]; then
            local valid=false
            if command -v jq &>/dev/null; then
                echo "$candidate" | jq '.agent' &>/dev/null && valid=true
            else
                valid=true
            fi
            if $valid; then
                ok "Regenerated successfully."
                GENERATED_CONFIG="$candidate"
                fix_tools_format
                return
            fi
        fi
        warn "Regeneration with $model produced invalid output."
    done

    warn "All regeneration attempts failed. Keeping previous configuration."
}

do_approval_loop() {
    phase 6 "Review and Approve"

    while true; do
        echo -e "  ${C_YELLOW}What would you like to do?${C_RESET}"
        echo ""
        echo -e "    ${C_GREEN}[A] Apply this configuration${C_RESET}"
        echo -e "    ${C_WHITE}[E] Edit the JSON in your text editor${C_RESET}"
        echo -e "    ${C_WHITE}[R] Regenerate with different instructions${C_RESET}"
        echo -e "    ${C_WHITE}[V] View the raw JSON${C_RESET}"
        echo -e "    ${C_RED}[Q] Quit without changes${C_RESET}"
        echo ""
        echo -n "  Your choice [A/E/R/V/Q]: "
        read -r choice
        choice=$(echo "$choice" | tr '[:lower:]' '[:upper:]')

        case "$choice" in
            A)
                APPROVAL_ACTION="apply"
                return
                ;;
            E)
                do_edit_config
                show_proposed_config
                ;;
            R)
                echo ""
                echo -n "  Instruction (e.g. 'use cheaper models', 'prefer Google'): "
                read -r instruction
                if [ -n "$instruction" ]; then
                    do_regenerate "$instruction"
                    show_proposed_config
                else
                    warn "No instruction provided."
                fi
                ;;
            V)
                echo ""
                echo -e "  ${C_DGRAY}--- BEGIN JSON ---${C_RESET}"
                echo -e "${C_GRAY}${GENERATED_CONFIG}${C_RESET}"
                echo -e "  ${C_DGRAY}--- END JSON ---${C_RESET}"
                echo ""
                ;;
            Q)
                APPROVAL_ACTION="quit"
                return
                ;;
            *)
                warn "Invalid choice. Enter A, E, R, V, or Q."
                ;;
        esac
    done
}

# ─────────────────────────────────────────────────────────────────────────────
# PHASE 7: APPLY
# ─────────────────────────────────────────────────────────────────────────────

do_apply_config() {
    phase 7 "Applying Configuration"

    local config_path
    config_path=$(get_config_path)
    local config_dir
    config_dir=$(get_config_dir)

    # Ensure directory
    if [ ! -d "$config_dir" ]; then
        step "Creating config directory: $config_dir"
        mkdir -p "$config_dir"
    fi

    # Backup
    local backup_path=""
    if [ -f "$config_path" ]; then
        local timestamp
        timestamp=$(date +%Y%m%d-%H%M%S)
        backup_path="${config_path}.backup.${timestamp}"
        step "Backing up existing config to:"
        info "  $backup_path"
        cp "$config_path" "$backup_path"
        ok "Backup created."

        # Smart merge with jq if available
        step "Merging: keeping your existing theme/tools/mcpServers, replacing agent block..."
        if command -v jq &>/dev/null; then
            local merged
            merged=$(jq -s '.[0] * .[1]' "$config_path" <(echo "$GENERATED_CONFIG") 2>/dev/null) || {
                warn "jq merge failed, writing proposed config as-is."
                merged="$GENERATED_CONFIG"
            }
            # Final safety pass: strip any lingering tools arrays from the merged result
            if echo "$merged" | jq -e '.agent | to_entries[] | select(.value.tools != null)' &>/dev/null; then
                warn "Merged config still has 'tools' keys -- removing..."
                merged=$(echo "$merged" | jq '.agent |= with_entries(del(.value.tools))' 2>/dev/null) || true
            fi
            echo "$merged" > "$config_path"
        else
            # Without jq, just overwrite
            warn "jq not available -- overwriting config (backup was saved)."
            echo "$GENERATED_CONFIG" > "$config_path"
        fi
    else
        echo "$GENERATED_CONFIG" > "$config_path"
    fi

    ok "Configuration written to:"
    info "  $config_path"

    # Verify
    step "Verifying..."
    if command -v jq &>/dev/null; then
        local agent_count
        agent_count=$(jq '.agent | length' "$config_path" 2>/dev/null) || agent_count="?"
        ok "Verified: ${agent_count} agents configured."
    else
        ok "Config written (install jq for verification)."
    fi

    # Summary
    echo ""
    echo -e "  ${C_GREEN}==============================================================${C_RESET}"
    echo -e "  ${C_GREEN} Configuration applied successfully!${C_RESET}"
    echo -e "  ${C_GREEN}==============================================================${C_RESET}"
    echo ""
    info "  Config  : $config_path"
    if [ -n "$backup_path" ]; then
        info "  Backup  : $backup_path"
    fi
    echo ""
    echo -e "  ${C_CYAN}Next steps:${C_RESET}"
    info "    1. Run 'opencode' to launch with your new agents"
    info "    2. Press Tab to cycle between primary agents (build, plan, build-pro)"
    info "    3. Type @agent-name to invoke subagents (e.g. @debug, @architect)"
    echo ""
}

# ─────────────────────────────────────────────────────────────────────────────
# MAIN
# ─────────────────────────────────────────────────────────────────────────────

GENERATED_CONFIG=""
APPROVAL_ACTION=""

main() {
    banner

    # Phase 1
    do_preflight || { echo ""; err "Preflight failed."; exit 1; }

    # Phase 2
    do_auth_onboarding || { echo ""; err "Auth setup failed."; exit 1; }

    # Phase 3
    do_model_discovery || true   # continue even if no models (fallback will handle it)

    # Phase 4
    do_ai_generation

    # Phase 5
    show_proposed_config

    # Phase 6
    do_approval_loop

    if [ "$APPROVAL_ACTION" = "quit" ]; then
        echo ""
        info "Exiting without changes. Your configuration was not modified."
        exit 0
    fi

    # Phase 7
    do_apply_config

    echo ""
    echo -e "  ${C_CYAN}Deluminator complete. Happy coding!${C_RESET}"
    echo ""
}

main
