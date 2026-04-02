<#
.SYNOPSIS
    Deluminator - OpenCode Auto-Configuration Wizard
.DESCRIPTION
    Full onboarding wizard that installs OpenCode, guides provider auth,
    discovers available models, uses AI to generate an optimal agent
    configuration, and applies it with user approval.
.NOTES
    Compatible with PowerShell 5.1+
    UTF-8 no-BOM output for OpenCode JSON compatibility
#>

param(
    [switch]$SkipInstall,
    [switch]$SkipAuth,
    [switch]$Quiet
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

# ─────────────────────────────────────────────────────────────────────────────
# CONSTANTS
# ─────────────────────────────────────────────────────────────────────────────

$SCRIPT_VERSION = "1.0.0"
$AI_MODEL       = "opencode/qwen3.6-plus-free"
$AI_FALLBACK    = "opencode/gpt-5-nano"
$UTF8_NO_BOM    = New-Object System.Text.UTF8Encoding($false)

# ─────────────────────────────────────────────────────────────────────────────
# HELPERS
# ─────────────────────────────────────────────────────────────────────────────

function Write-Banner {
    $ver = $SCRIPT_VERSION
    Write-Host ""
    Write-Host "    +==============================================================+" -ForegroundColor Cyan
    Write-Host "    |                                                              |" -ForegroundColor Cyan
    Write-Host "    |              DELUMINATOR  v$ver                          |" -ForegroundColor Cyan
    Write-Host "    |              OpenCode Auto-Configuration Wizard              |" -ForegroundColor Cyan
    Write-Host "    |                                                              |" -ForegroundColor Cyan
    Write-Host "    +==============================================================+" -ForegroundColor Cyan
    Write-Host ""
}

function Write-Phase {
    param([int]$Number, [string]$Title)
    Write-Host ""
    Write-Host "  -- Phase $Number/7: $Title --" -ForegroundColor Yellow
    Write-Host ""
}

function Write-Step {
    param([string]$Message)
    Write-Host "  -> $Message" -ForegroundColor White
}

function Write-Ok {
    param([string]$Message)
    Write-Host "  [OK] $Message" -ForegroundColor Green
}

function Write-Warn {
    param([string]$Message)
    Write-Host "  [!!] $Message" -ForegroundColor DarkYellow
}

function Write-Err {
    param([string]$Message)
    Write-Host "  [ERR] $Message" -ForegroundColor Red
}

function Write-Info {
    param([string]$Message)
    Write-Host "  $Message" -ForegroundColor Gray
}

function Get-GlobalConfigDir {
    $configHome = $env:OPENCODE_CONFIG_DIR
    if ($configHome) { return $configHome }
    $configHome = $env:XDG_CONFIG_HOME
    if ($configHome) {
        return Join-Path $configHome "opencode"
    }
    return Join-Path (Join-Path $env:USERPROFILE ".config") "opencode"
}

function Get-GlobalConfigPath {
    return Join-Path (Get-GlobalConfigDir) "opencode.json"
}

function Read-JsonFile {
    param([string]$Path)
    if (-not (Test-Path $Path)) { return $null }
    $raw = [System.IO.File]::ReadAllText($Path, $UTF8_NO_BOM)
    return $raw | ConvertFrom-Json
}

function Write-JsonFile {
    param([string]$Path, [object]$Data)
    $dir = Split-Path $Path -Parent
    if (-not (Test-Path $dir)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }
    $json = $Data | ConvertTo-Json -Depth 20
    [System.IO.File]::WriteAllText($Path, $json, $UTF8_NO_BOM)
}

function Prompt-Choice {
    param(
        [string]$Question,
        [string[]]$Choices,
        [int]$Default = 0
    )
    Write-Host ""
    Write-Host "  $Question" -ForegroundColor Yellow
    Write-Host ""
    for ($i = 0; $i -lt $Choices.Length; $i++) {
        if ($i -eq $Default) {
            $marker = "*"
        } else {
            $marker = " "
        }
        Write-Host "    [$($i+1)] $marker $($Choices[$i])" -ForegroundColor White
    }
    Write-Host ""
    $response = Read-Host "  Choice [default: $($Default+1)]"
    if ([string]::IsNullOrWhiteSpace($response)) { return $Default }
    try {
        $idx = [int]$response - 1
    } catch {
        return $Default
    }
    if ($idx -lt 0 -or $idx -ge $Choices.Length) { return $Default }
    return $idx
}

function Prompt-YesNo {
    param([string]$Question, [bool]$Default = $true)
    if ($Default) { $hint = "[Y/n]" } else { $hint = "[y/N]" }
    $response = Read-Host "  $Question $hint"
    if ([string]::IsNullOrWhiteSpace($response)) { return $Default }
    return $response.Trim().ToLower().StartsWith("y")
}

# ─────────────────────────────────────────────────────────────────────────────
# BUNDLED FALLBACK TEMPLATE
# ─────────────────────────────────────────────────────────────────────────────

function Get-FallbackTemplate {
    return @'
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
      "permission": { "edit": "deny", "bash": "deny", "webfetch": "allow" }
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
      "permission": { "edit": "deny", "bash": "deny", "webfetch": "allow" }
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
'@
}

# ─────────────────────────────────────────────────────────────────────────────
# PHASE 1: PREFLIGHT
# ─────────────────────────────────────────────────────────────────────────────

function Invoke-Preflight {
    Write-Phase 1 "Preflight"

    if ($SkipInstall) {
        Write-Info "Skipping install check (--SkipInstall)"
    }

    $oc = Get-Command "opencode" -ErrorAction SilentlyContinue
    if ($oc) {
        try {
            $version = (& opencode version 2>$null) | Out-String
            $version = $version.Trim()
        } catch {
            $version = "(unknown version)"
        }
        Write-Ok "OpenCode found: $version"
        return $true
    }

    if ($SkipInstall) {
        Write-Err "OpenCode is not installed and -SkipInstall was specified."
        Write-Info "Install manually: winget install SST.opencode"
        return $false
    }

    Write-Warn "OpenCode is not installed."
    $install = Prompt-YesNo "Install OpenCode via winget?" $true
    if (-not $install) {
        Write-Err "OpenCode is required. Exiting."
        return $false
    }

    Write-Step "Installing OpenCode via winget..."
    try {
        & winget install SST.opencode --accept-package-agreements --accept-source-agreements 2>&1 | ForEach-Object { Write-Info $_ }

        # Refresh PATH so we can find the newly installed binary
        $machinePath = [System.Environment]::GetEnvironmentVariable("Path", "Machine")
        $userPath    = [System.Environment]::GetEnvironmentVariable("Path", "User")
        $env:Path    = "$machinePath;$userPath"

        $oc = Get-Command "opencode" -ErrorAction SilentlyContinue
        if ($oc) {
            try {
                $version = (& opencode version 2>$null) | Out-String
                $version = $version.Trim()
            } catch {
                $version = "(installed)"
            }
            Write-Ok "OpenCode installed: $version"
            return $true
        } else {
            Write-Err "Installation completed but 'opencode' not found on PATH."
            Write-Info "You may need to restart your terminal, then run this script again."
            return $false
        }
    } catch {
        Write-Err "Failed to install OpenCode: $_"
        Write-Info "Try manually: winget install SST.opencode"
        return $false
    }
}

# ─────────────────────────────────────────────────────────────────────────────
# PHASE 2: AUTH ONBOARDING
# ─────────────────────────────────────────────────────────────────────────────

function Get-AuthProviders {
    try {
        $output = & opencode auth list 2>&1 | Out-String
        return $output.Trim()
    } catch {
        return ""
    }
}

function Invoke-AuthOnboarding {
    Write-Phase 2 "Authentication"

    if ($SkipAuth) {
        Write-Info "Skipping auth check (-SkipAuth)"
        return $true
    }

    Write-Step "Checking authenticated providers..."
    $authOutput = Get-AuthProviders

    if ([string]::IsNullOrWhiteSpace($authOutput)) {
        Write-Info "No providers authenticated yet."
    } else {
        Write-Info "Current auth status:"
        Write-Host ""
        foreach ($line in ($authOutput -split "`n")) {
            Write-Host "    $($line.Trim())" -ForegroundColor Gray
        }
        Write-Host ""
    }

    # Check for opencode provider
    $hasOpenCode = $authOutput -match "(?i)opencode"

    if (-not $hasOpenCode) {
        Write-Warn "OpenCode Zen provider is not authenticated."
        Write-Info "The wizard needs OpenCode Zen (free) to generate configurations."
        Write-Host ""
        Write-Step "Launching 'opencode auth login' -- please select OpenCode as the provider."
        Write-Host ""

        & opencode auth login
        Start-Sleep -Seconds 2

        $authOutput = Get-AuthProviders
        $hasOpenCode = $authOutput -match "(?i)opencode"
        if (-not $hasOpenCode) {
            Write-Warn "OpenCode Zen still not detected. Will use fallback templates if AI generation fails."
        } else {
            Write-Ok "OpenCode Zen authenticated."
        }
    } else {
        Write-Ok "OpenCode Zen is authenticated."
    }

    # Offer to add more providers
    $addMore = Prompt-YesNo "Would you like to add more providers (Google, OpenAI, Anthropic, Perplexity, GitHub Copilot)?" $false
    while ($addMore) {
        $providers = @(
            "Google (Gemini models)",
            "OpenAI (GPT models)",
            "Anthropic (Claude models)",
            "Perplexity (Sonar -- web-connected)",
            "GitHub Copilot (bundled models)",
            "Done -- no more providers"
        )
        $choice = Prompt-Choice "Select a provider to authenticate:" $providers 0
        if ($choice -eq ($providers.Length - 1)) {
            break
        }
        Write-Host ""
        Write-Step "Launching 'opencode auth login' -- please select the matching provider."
        Write-Host ""
        & opencode auth login
        Start-Sleep -Seconds 2
        $addMore = Prompt-YesNo "Add another provider?" $false
    }

    # Final summary
    Write-Host ""
    Write-Step "Final authentication status:"
    $authOutput = Get-AuthProviders
    if (-not [string]::IsNullOrWhiteSpace($authOutput)) {
        Write-Host ""
        foreach ($line in ($authOutput -split "`n")) {
            Write-Host "    $($line.Trim())" -ForegroundColor Gray
        }
        Write-Host ""
    }
    Write-Ok "Authentication phase complete."
    return $true
}

# ─────────────────────────────────────────────────────────────────────────────
# PHASE 3: MODEL DISCOVERY
# ─────────────────────────────────────────────────────────────────────────────

function Invoke-ModelDiscovery {
    Write-Phase 3 "Model Discovery"

    Write-Step "Refreshing model cache..."
    try {
        & opencode models --refresh 2>&1 | Out-Null
    } catch {
        Write-Warn "Could not refresh model cache. Using cached data."
    }

    Write-Step "Discovering available models..."
    $rawOutput = ""
    try {
        $rawOutput = & opencode models --verbose 2>&1 | Out-String
    } catch {
        Write-Warn "'opencode models --verbose' failed, trying without --verbose..."
        try {
            $rawOutput = & opencode models 2>&1 | Out-String
        } catch {
            Write-Err "Failed to discover models."
            return @{ Raw = ""; Models = @(); Providers = @{} }
        }
    }

    if ([string]::IsNullOrWhiteSpace($rawOutput)) {
        Write-Err "No models discovered. Check your provider authentication."
        return @{ Raw = ""; Models = @(); Providers = @{} }
    }

    # Parse model lines -- expect "provider/model-name" patterns
    $models = @()
    $providers = @{}
    foreach ($line in ($rawOutput -split "`n")) {
        $trimmed = $line.Trim()
        # Match provider/model pattern (may appear anywhere on the line)
        if ($trimmed -match "([a-zA-Z0-9_-]+)/([a-zA-Z0-9._-]+)") {
            $provider  = $Matches[1]
            $modelName = $Matches[2]
            $fullName  = "$provider/$modelName"

            # Avoid duplicates
            if ($models -notcontains $fullName) {
                $models += $fullName
                if (-not $providers.ContainsKey($provider)) {
                    $providers[$provider] = @()
                }
                $providers[$provider] += $modelName
            }
        }
    }

    Write-Ok "Discovered $($models.Count) models from $($providers.Keys.Count) provider(s)."
    Write-Host ""

    # Summary table
    Write-Host "    Provider             Models Found" -ForegroundColor Cyan
    Write-Host "    ----------------------------------------" -ForegroundColor DarkGray
    foreach ($p in ($providers.Keys | Sort-Object)) {
        $count = $providers[$p].Count
        Write-Host ("    {0,-20} {1}" -f $p, $count) -ForegroundColor White
    }
    Write-Host "    ----------------------------------------" -ForegroundColor DarkGray
    Write-Host ("    {0,-20} {1}" -f "Total", $models.Count) -ForegroundColor Cyan
    Write-Host ""

    return @{
        Raw       = $rawOutput
        Models    = $models
        Providers = $providers
    }
}

# ─────────────────────────────────────────────────────────────────────────────
# PHASE 4: AI-POWERED CONFIGURATION GENERATION
# ─────────────────────────────────────────────────────────────────────────────

function Build-AIPrompt {
    param([string]$ModelList)

    return @"
You are an OpenCode configuration generator. Create an optimal opencode.json agent configuration using ONLY the available models listed below.

AVAILABLE MODELS (discovered on this system):
$ModelList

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
5. Read-only agents (plan, code-review, research) must have: "permission": { "edit": "deny", "bash": "deny", "webfetch": "allow" }
6. explore, general, code-review, debug, architect, large-context, deep-reason, and research must have: "mode": "subagent"
7. build, plan, build-pro must NOT have "mode" set
8. For large-context, prefer models known for large context windows (gemini flash = 1M tokens)
9. NEVER use a "tools" key with an array value -- use "permission" objects instead

OUTPUT: Return ONLY valid JSON -- no markdown fences, no commentary, no explanation. Structure:
{
  "theme": { "primary": "#4FC3F7", "secondary": "#81C784", "border": "#616161", "muted": "#9E9E9E" },
  "agent": {
    "agent-name": {
      "model": "provider/model-name",
      "description": "short description",
      "mode": "subagent (only for subagents)",
      "prompt": "system prompt for this agent",
      "permission": { "edit": "deny", "bash": "deny", "webfetch": "allow" }
    }
  }
}
"@
}

function Invoke-AIGeneration {
    param([hashtable]$Discovery)

    Write-Phase 4 "AI Configuration Generation"

    if ($Discovery.Models.Count -eq 0) {
        Write-Warn "No models discovered. Using fallback template."
        return Get-FallbackTemplate
    }

    $modelList = ($Discovery.Models | Sort-Object) -join "`n"
    $prompt    = Build-AIPrompt -ModelList $modelList

    # Try AI models in order
    $modelsToTry = @($AI_MODEL, $AI_FALLBACK)
    $aiResult    = $null

    foreach ($model in $modelsToTry) {
        if ($Discovery.Models -notcontains $model) {
            Write-Info "Suggester model $model not available, skipping..."
            continue
        }

        Write-Step "Generating configuration using $model ..."
        Write-Info "(This may take 30-60 seconds)"
        try {
            $rawResult = & opencode run --model $model $prompt 2>&1 | Out-String

            if (-not [string]::IsNullOrWhiteSpace($rawResult)) {
                # Extract the outermost JSON object containing "agent"
                $jsonMatch = [regex]::Match($rawResult, '\{[\s\S]*"agent"\s*:\s*\{[\s\S]*\}[\s\S]*\}')
                if ($jsonMatch.Success) {
                    $candidate = $jsonMatch.Value
                    try {
                        $parsed = $candidate | ConvertFrom-Json
                        if ($parsed.agent) {
                            $aiResult = $candidate
                            Write-Ok "Configuration generated successfully with $model."
                            break
                        }
                    } catch {
                        Write-Warn "AI returned malformed JSON from $model. Trying next..."
                    }
                } else {
                    Write-Warn "Could not extract JSON config from $model response. Trying next..."
                }
            } else {
                Write-Warn "Empty response from $model. Trying next..."
            }
        } catch {
            Write-Warn "Failed to run $model : $_"
        }
    }

    if ($null -eq $aiResult) {
        Write-Warn "AI generation failed. Falling back to bundled template."
        Write-Step "Building configuration from template + discovered models..."
        $aiResult = Get-FallbackTemplate
        $aiResult = Resolve-FallbackPlaceholders -Template $aiResult -Discovery $Discovery
        $aiResult = Fix-ToolsFormat -ConfigJson $aiResult
        Write-Ok "Fallback configuration built."
    } else {
        # Post-process: fix any deprecated tools arrays the AI may have generated
        $aiResult = Fix-ToolsFormat -ConfigJson $aiResult
        # Validate model references
        $aiResult = Invoke-ModelValidation -ConfigJson $aiResult -Discovery $Discovery
    }

    return $aiResult
}

function Resolve-FallbackPlaceholders {
    param([string]$Template, [hashtable]$Discovery)

    $models = $Discovery.Models

    # Categorize models by cost tier using heuristics (check premium BEFORE mid to avoid sonnet-4.6 matching "sonnet" as mid)
    $freeModels    = @($models | Where-Object { $_ -match "^opencode/" -or $_ -match "free" -or $_ -match "^github-copilot/(gpt-5-mini|gpt-4\.1|gpt-4\.1-mini)$" })
    $premiumModels = @($models | Where-Object { $_ -match "(opus|sonnet-4\.6|gpt-5\.4|gpt-5\.2|gpt-5[^.\d]|o3-|o1-)" })
    $midModels     = @($models | Where-Object { $_ -match "(sonnet|gemini.*pro|codex|gpt-5\.3)" -and $_ -notin $premiumModels })
    $cheapModels   = @($models | Where-Object { $_ -match "(gemini.*flash|haiku|grok.*fast|mini|nano|small)" -and $_ -notmatch "^opencode/" -and $_ -notin $freeModels })

    # Ultimate fallback: just use whatever we have
    $anyModel = if ($models.Count -gt 0) { $models[0] } else { $AI_MODEL }

    # Pick best available for each slot
    $free1   = if ($freeModels.Count -gt 0) { $freeModels[0] } else { $anyModel }
    $free2   = if ($freeModels.Count -gt 1) { $freeModels[1] } else { $free1 }
    $cheap1  = if ($cheapModels.Count -gt 0) { $cheapModels[0] } else { $free1 }
    $cheap2  = if ($cheapModels.Count -gt 1) { $cheapModels[1] } else { $cheap1 }
    $cheap3  = if ($cheapModels.Count -gt 2) { $cheapModels[2] } else { $cheap1 }
    $mid1    = if ($midModels.Count -gt 0)   { $midModels[0] }   else { $cheap1 }
    $mid2    = if ($midModels.Count -gt 1)   { $midModels[1] }   else { $mid1 }
    $premium = if ($premiumModels.Count -gt 0) { $premiumModels[0] } else { $mid1 }

    $result = $Template
    $result = $result -replace "PLACEHOLDER_BUILD",        $free1
    $result = $result -replace "PLACEHOLDER_PLAN",         $free1
    $result = $result -replace "PLACEHOLDER_BUILDPRO",     $mid1
    $result = $result -replace "PLACEHOLDER_EXPLORE",      $free2
    $result = $result -replace "PLACEHOLDER_GENERAL",      $cheap1
    $result = $result -replace "PLACEHOLDER_CODEREVIEW",   $cheap2
    $result = $result -replace "PLACEHOLDER_DEBUG",        $cheap3
    $result = $result -replace "PLACEHOLDER_ARCHITECT",    $mid2
    $result = $result -replace "PLACEHOLDER_LARGECONTEXT", $cheap1
    $result = $result -replace "PLACEHOLDER_DEEPREASON",   $premium

    # Add research agent if perplexity is available
    $perplexityModel = $models | Where-Object { $_ -match "^perplexity/" } | Select-Object -First 1
    if ($perplexityModel) {
        # Inject research agent before the closing braces
        $researchBlock = @"
,
    "research": {
      "model": "$perplexityModel",
      "description": "Web-connected research (read-only)",
      "mode": "subagent",
      "prompt": "You are a web research specialist with real-time internet access. Look up documentation, find best practices, compare libraries, and verify version compatibility. Provide sources for your findings. You MUST NOT modify files.",
      "permission": { "edit": "deny", "bash": "deny", "webfetch": "allow" }
    }
"@
        # Insert before the last two closing braces (closing agent + closing root)
        $result = $result -replace '(\s*"deep-reason"\s*:\s*\{[^}]+\})\s*\}\s*\}', "`$1$researchBlock`n  }`n}"
    }

    return $result
}

function Invoke-ModelValidation {
    param([string]$ConfigJson, [hashtable]$Discovery)

    try {
        $config = $ConfigJson | ConvertFrom-Json
        $invalidFound = $false

        foreach ($prop in $config.agent.PSObject.Properties) {
            $agentModel = $prop.Value.model
            if ($agentModel -and ($Discovery.Models -notcontains $agentModel)) {
                Write-Warn "Agent '$($prop.Name)' references model '$agentModel' which was not discovered."
                $invalidFound = $true
            }
        }

        if ($invalidFound) {
            Write-Warn "Some models may not work. You can fix them in the Edit step."
        } else {
            Write-Ok "All model references validated against discovered models."
        }
    } catch {
        Write-Warn "Could not validate model references: $_"
    }

    return $ConfigJson
}

function Fix-ToolsFormat {
    param([string]$ConfigJson)

    # Post-processing: remove or convert any "tools" key from agent definitions.
    # OpenCode rejects "tools" arrays entirely (even empty "tools": []).
    # - Empty array [] -> just remove it (agent keeps full default permissions)
    # - Non-empty array ["read","glob",...] -> convert to "permission" deny object, then remove tools
    # - Object (deprecated format) -> convert to "permission" deny/allow object, then remove tools
    try {
        $config = $ConfigJson | ConvertFrom-Json
        $modified = $false

        foreach ($prop in $config.agent.PSObject.Properties) {
            $agent = $prop.Value
            $toolsProp = $agent.PSObject.Properties | Where-Object { $_.Name -eq "tools" }
            if ($toolsProp) {
                $toolsVal = $toolsProp.Value
                if ($toolsVal -is [System.Array]) {
                    if ($toolsVal.Count -gt 0) {
                        # Non-empty array -> read-only permission
                        Write-Warn "Agent '$($prop.Name)' has deprecated 'tools' array -- converting to 'permission' object."
                        $permObj = New-Object PSObject
                        $permObj | Add-Member -MemberType NoteProperty -Name "edit" -Value "deny"
                        $permObj | Add-Member -MemberType NoteProperty -Name "bash" -Value "deny"
                        $permObj | Add-Member -MemberType NoteProperty -Name "webfetch" -Value "allow"
                        $agent | Add-Member -MemberType NoteProperty -Name "permission" -Value $permObj -Force
                    } else {
                        # Empty array -> just remove (full permissions)
                        Write-Warn "Agent '$($prop.Name)' has empty 'tools' array -- removing."
                    }
                    $agent.PSObject.Properties.Remove("tools")
                    $modified = $true
                } elseif ($toolsVal -is [PSCustomObject]) {
                    # Object format (also deprecated) -> convert to permission
                    Write-Warn "Agent '$($prop.Name)' has deprecated 'tools' object -- converting to 'permission'."
                    $permObj = New-Object PSObject
                    foreach ($tp in $toolsVal.PSObject.Properties) {
                        if ($tp.Value -eq $false) { $pval = "deny" }
                        elseif ($tp.Value -eq $true) { $pval = "allow" }
                        else { $pval = $tp.Value }
                        $permObj | Add-Member -MemberType NoteProperty -Name $tp.Name -Value $pval
                    }
                    $agent | Add-Member -MemberType NoteProperty -Name "permission" -Value $permObj -Force
                    $agent.PSObject.Properties.Remove("tools")
                    $modified = $true
                }
            }
        }

        if ($modified) {
            Write-Ok "Removed/converted deprecated 'tools' keys."
            return $config | ConvertTo-Json -Depth 20
        }
    } catch {
        Write-Warn "Could not post-process tools format: $_"
    }

    return $ConfigJson
}

# ─────────────────────────────────────────────────────────────────────────────
# PHASE 5: PRESENTATION
# ─────────────────────────────────────────────────────────────────────────────

function Get-CostTag {
    param([string]$ModelName)

    if (-not $ModelName) { return "[?]" }

    if ($ModelName -match "^opencode/" -or $ModelName -match "free" -or
        $ModelName -match "^github-copilot/(gpt-5-mini|gpt-4\.1|gpt-4\.1-mini)$") {
        return "[FREE]"
    }
    if ($ModelName -match "(opus|sonnet-4\.6|gpt-5\.4|gpt-5\.2|o3|o1|gpt-5[^.\d])") {
        return "[$$$]"
    }
    if ($ModelName -match "(sonnet|pro|codex|gpt-5\.3)") {
        return "[$$]"
    }
    if ($ModelName -match "(haiku|flash|grok|mini|nano|small|sonar)") {
        return "[$]"
    }
    return "[$]"
}

function Show-ProposedConfig {
    param([string]$ConfigJson)

    Write-Phase 5 "Proposed Configuration"

    try {
        $config = $ConfigJson | ConvertFrom-Json
    } catch {
        Write-Err "Cannot parse proposed configuration as JSON."
        Write-Host $ConfigJson
        return
    }

    $agents = $config.agent

    Write-Host "  ==============================================================" -ForegroundColor Cyan
    Write-Host "   DELUMINATOR - Proposed Agent Configuration" -ForegroundColor Cyan
    Write-Host "  ==============================================================" -ForegroundColor Cyan
    Write-Host ""

    # Primary agents
    Write-Host "  Primary Agents (Tab to switch):" -ForegroundColor Yellow
    Write-Host ("    {0,-16} {1,-42} {2}" -f "AGENT", "MODEL", "COST") -ForegroundColor DarkGray
    Write-Host "    ---------------------------------------------------------------" -ForegroundColor DarkGray
    foreach ($prop in $agents.PSObject.Properties) {
        $agent = $prop.Value
        $mode = $agent.mode
        if (-not $mode -or $mode -ne "subagent") {
            $costTag = Get-CostTag $agent.model
            Write-Host ("    {0,-16} {1,-42} {2}" -f $prop.Name, $agent.model, $costTag) -ForegroundColor White
        }
    }

    Write-Host ""
    Write-Host "  Subagents (auto-invoked or @mention):" -ForegroundColor Yellow
    Write-Host ("    {0,-16} {1,-42} {2}" -f "AGENT", "MODEL", "COST") -ForegroundColor DarkGray
    Write-Host "    ---------------------------------------------------------------" -ForegroundColor DarkGray
    foreach ($prop in $agents.PSObject.Properties) {
        $agent = $prop.Value
        $mode = $agent.mode
        if ($mode -eq "subagent") {
            $costTag = Get-CostTag $agent.model
            Write-Host ("    {0,-16} {1,-42} {2}" -f $prop.Name, $agent.model, $costTag) -ForegroundColor White
        }
    }

    # Count tiers
    $freeCnt = 0; $cheapCnt = 0; $midCnt = 0; $premCnt = 0
    foreach ($prop in $agents.PSObject.Properties) {
        $tag = Get-CostTag $prop.Value.model
        switch ($tag) {
            "[FREE]" { $freeCnt++ }
            "[$]"    { $cheapCnt++ }
            "[$$]"   { $midCnt++ }
            "[$$$]"  { $premCnt++ }
        }
    }
    $totalAgents = ($agents.PSObject.Properties | Measure-Object).Count

    Write-Host ""
    Write-Host "  Summary: $totalAgents agents total" -ForegroundColor Cyan
    Write-Host "    [FREE] $freeCnt  |  [$] $cheapCnt  |  [$$] $midCnt  |  [$$$] $premCnt" -ForegroundColor Gray
    Write-Host ""
    Write-Host "  ==============================================================" -ForegroundColor Cyan
    Write-Host ""
}

# ─────────────────────────────────────────────────────────────────────────────
# PHASE 6: USER APPROVAL
# ─────────────────────────────────────────────────────────────────────────────

function Invoke-ApprovalLoop {
    param(
        [string]$ConfigJson,
        [hashtable]$Discovery
    )

    Write-Phase 6 "Review and Approve"

    while ($true) {
        Write-Host "  What would you like to do?" -ForegroundColor Yellow
        Write-Host ""
        Write-Host "    [A] Apply this configuration" -ForegroundColor Green
        Write-Host "    [E] Edit the JSON in your text editor" -ForegroundColor White
        Write-Host "    [R] Regenerate with different instructions" -ForegroundColor White
        Write-Host "    [V] View the raw JSON" -ForegroundColor White
        Write-Host "    [Q] Quit without changes" -ForegroundColor Red
        Write-Host ""

        $choice = Read-Host "  Your choice [A/E/R/V/Q]"
        $choice = $choice.Trim().ToUpper()

        switch ($choice) {
            "A" {
                return @{ Action = "apply"; Config = $ConfigJson }
            }
            "E" {
                $ConfigJson = Invoke-EditConfig -ConfigJson $ConfigJson
                Show-ProposedConfig -ConfigJson $ConfigJson
            }
            "R" {
                Write-Host ""
                $instruction = Read-Host "  Instruction (e.g. 'use cheaper models', 'prefer Google', 'add more free agents')"
                if (-not [string]::IsNullOrWhiteSpace($instruction)) {
                    $ConfigJson = Invoke-Regenerate -Discovery $Discovery -Instruction $instruction -PreviousConfig $ConfigJson
                    Show-ProposedConfig -ConfigJson $ConfigJson
                } else {
                    Write-Warn "No instruction provided. Keeping current config."
                }
            }
            "V" {
                Write-Host ""
                Write-Host "  --- BEGIN JSON ---" -ForegroundColor DarkGray
                Write-Host $ConfigJson -ForegroundColor Gray
                Write-Host "  --- END JSON ---" -ForegroundColor DarkGray
                Write-Host ""
            }
            "Q" {
                return @{ Action = "quit"; Config = $ConfigJson }
            }
            default {
                Write-Warn "Invalid choice. Enter A, E, R, V, or Q."
            }
        }
    }
}

function Invoke-EditConfig {
    param([string]$ConfigJson)

    $timestamp = Get-Date -Format "yyyyMMdd-HHmmss"
    $tmpFile = Join-Path $env:TEMP "deluminator-edit-$timestamp.json"
    [System.IO.File]::WriteAllText($tmpFile, $ConfigJson, $UTF8_NO_BOM)

    # Find an editor
    $editor = $env:EDITOR
    if (-not $editor) { $editor = $env:VISUAL }
    if (-not $editor) {
        # Try VS Code, then notepad
        $vscode = Get-Command "code" -ErrorAction SilentlyContinue
        if ($vscode) {
            $editor = "code --wait"
        } else {
            $editor = "notepad"
        }
    }

    Write-Step "Opening in $editor ..."
    Write-Info "Save and close the editor when done."

    # Handle editors with arguments (e.g. "code --wait")
    $editorParts = $editor -split " ", 2
    $editorCmd   = $editorParts[0]
    $editorArgs  = if ($editorParts.Length -gt 1) { "$($editorParts[1]) `"$tmpFile`"" } else { "`"$tmpFile`"" }

    try {
        Start-Process -FilePath $editorCmd -ArgumentList $editorArgs -Wait -NoNewWindow
    } catch {
        # Fallback: just invoke directly
        & $editorCmd $tmpFile | Out-Null
    }

    Write-Step "Reading edited file..."
    try {
        $edited = [System.IO.File]::ReadAllText($tmpFile, $UTF8_NO_BOM)
        $null = $edited | ConvertFrom-Json
        Write-Ok "Edited configuration is valid JSON."
        Remove-Item $tmpFile -ErrorAction SilentlyContinue
        return $edited
    } catch {
        Write-Err "Edited file is not valid JSON: $_"
        Write-Warn "Reverting to previous configuration."
        Remove-Item $tmpFile -ErrorAction SilentlyContinue
        return $ConfigJson
    }
}

function Invoke-Regenerate {
    param(
        [hashtable]$Discovery,
        [string]$Instruction,
        [string]$PreviousConfig
    )

    $modelList = ($Discovery.Models | Sort-Object) -join "`n"

    $prompt = @"
You are an OpenCode configuration generator. Modify the configuration below based on the user's instruction.

AVAILABLE MODELS:
$modelList

CURRENT CONFIGURATION:
$PreviousConfig

USER INSTRUCTION: $Instruction

RULES:
- ONLY use models from AVAILABLE MODELS
- Keep the same JSON structure with theme and agent blocks
- Subagents must have "mode": "subagent"
- Read-only agents (plan, code-review, research) must have: "permission": { "edit": "deny", "bash": "deny", "webfetch": "allow" }
- NEVER use a "tools" key with an array value -- use "permission" objects instead
- Cost hierarchy: build/plan/explore=FREE, general/code-review/debug/large-context=budget, build-pro=mid, architect=premium-mid, deep-reason=MOST EXPENSIVE (opus, gpt-5.4, sonnet-4.6)
- Prefer github-copilot/ models for free tier over opencode/ models

Return ONLY valid JSON. No markdown fences, no commentary.
"@

    $modelsToTry = @($AI_MODEL, $AI_FALLBACK)
    foreach ($model in $modelsToTry) {
        if ($Discovery.Models -notcontains $model) { continue }

        Write-Step "Regenerating with $model ..."
        try {
            $rawResult = & opencode run --model $model $prompt 2>&1 | Out-String
            $jsonMatch = [regex]::Match($rawResult, '\{[\s\S]*"agent"\s*:\s*\{[\s\S]*\}[\s\S]*\}')
            if ($jsonMatch.Success) {
                try {
                    $parsed = $jsonMatch.Value | ConvertFrom-Json
                    if ($parsed.agent) {
                        Write-Ok "Regenerated successfully."
                        return (Fix-ToolsFormat -ConfigJson $jsonMatch.Value)
                    }
                } catch { }
            }
        } catch { }
        Write-Warn "Regeneration with $model failed."
    }

    Write-Warn "All regeneration attempts failed. Keeping previous configuration."
    return $PreviousConfig
}

# ─────────────────────────────────────────────────────────────────────────────
# PHASE 7: APPLY CONFIGURATION
# ─────────────────────────────────────────────────────────────────────────────

function Invoke-ApplyConfig {
    param([string]$ConfigJson)

    Write-Phase 7 "Applying Configuration"

    $configPath = Get-GlobalConfigPath
    $configDir  = Get-GlobalConfigDir

    # Ensure directory exists
    if (-not (Test-Path $configDir)) {
        Write-Step "Creating config directory: $configDir"
        New-Item -ItemType Directory -Path $configDir -Force | Out-Null
    }

    # Backup existing config
    $backupPath = $null
    if (Test-Path $configPath) {
        $timestamp  = Get-Date -Format "yyyyMMdd-HHmmss"
        $backupPath = "$configPath.backup.$timestamp"
        Write-Step "Backing up existing config to:"
        Write-Info "  $backupPath"
        Copy-Item $configPath $backupPath -Force
        Write-Ok "Backup created."

        # Smart merge: preserve non-agent settings from existing config
        Write-Step "Merging: keeping your existing theme/tools/mcpServers, replacing agent block..."
        try {
            $existing = Read-JsonFile -Path $configPath
            $proposed = $ConfigJson | ConvertFrom-Json

            if ($existing) {
                # Overlay all proposed properties onto existing
                foreach ($prop in $proposed.PSObject.Properties) {
                    $existing | Add-Member -MemberType NoteProperty -Name $prop.Name -Value $prop.Value -Force
                }
                $finalJson = $existing | ConvertTo-Json -Depth 20
            } else {
                $finalJson = $ConfigJson
            }
            # Final safety pass: strip any lingering tools arrays from the merged result
            $finalJson = Fix-ToolsFormat -ConfigJson $finalJson
        } catch {
            Write-Warn "Smart merge failed ($_ ), writing proposed config as-is."
            $finalJson = $ConfigJson
        }
    } else {
        $finalJson = $ConfigJson
    }

    # Write config (UTF-8 no BOM)
    Write-Step "Writing configuration to:"
    Write-Info "  $configPath"
    [System.IO.File]::WriteAllText($configPath, $finalJson, $UTF8_NO_BOM)
    Write-Ok "Configuration written."

    # Verify
    Write-Step "Verifying..."
    try {
        $verify = Read-JsonFile -Path $configPath
        if ($verify.agent) {
            $agentCount = ($verify.agent.PSObject.Properties | Measure-Object).Count
            Write-Ok "Verified: $agentCount agents configured."
        } else {
            Write-Warn "Config written but 'agent' block not found. Check the file manually."
        }
    } catch {
        Write-Warn "Verification parse failed: $_"
    }

    # Success summary
    Write-Host ""
    Write-Host "  ==============================================================" -ForegroundColor Green
    Write-Host "   Configuration applied successfully!" -ForegroundColor Green
    Write-Host "  ==============================================================" -ForegroundColor Green
    Write-Host ""
    Write-Info "  Config  : $configPath"
    if ($backupPath) {
        Write-Info "  Backup  : $backupPath"
    }
    Write-Host ""
    Write-Host "  Next steps:" -ForegroundColor Cyan
    Write-Info "    1. Run 'opencode' to launch with your new agents"
    Write-Info "    2. Press Tab to cycle between primary agents (build, plan, build-pro)"
    Write-Info "    3. Type @agent-name to invoke subagents (e.g. @debug, @architect)"
    Write-Host ""
}

# ─────────────────────────────────────────────────────────────────────────────
# MAIN
# ─────────────────────────────────────────────────────────────────────────────

function Main {
    Write-Banner

    # Phase 1: Preflight
    $ready = Invoke-Preflight
    if (-not $ready) {
        Write-Host ""
        Write-Err "Preflight failed. Cannot continue."
        exit 1
    }

    # Phase 2: Auth
    $authOk = Invoke-AuthOnboarding
    if (-not $authOk) {
        Write-Host ""
        Write-Err "Authentication setup failed. Cannot continue."
        exit 1
    }

    # Phase 3: Discovery
    $discovery = Invoke-ModelDiscovery

    # Phase 4: AI Generation
    $configJson = Invoke-AIGeneration -Discovery $discovery

    # Phase 5: Present
    Show-ProposedConfig -ConfigJson $configJson

    # Phase 6: Approval
    $result = Invoke-ApprovalLoop -ConfigJson $configJson -Discovery $discovery

    if ($result.Action -eq "quit") {
        Write-Host ""
        Write-Info "Exiting without changes. Your configuration was not modified."
        exit 0
    }

    # Phase 7: Apply
    Invoke-ApplyConfig -ConfigJson $result.Config

    Write-Host ""
    Write-Host "  Deluminator complete. Happy coding!" -ForegroundColor Cyan
    Write-Host ""
}

# Entry point
Main
