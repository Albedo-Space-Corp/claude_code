# Claude Code and Codex with AWS Bedrock at Albedo

Run [Claude Code](https://claude.ai/claude-code) using AWS Bedrock infrastructure at Albedo (ITAR compliant).

## Prime Agent setup

**Apple Silicon macOS or x86_64/arm64 Linux:**
```bash
bash <(curl -fsSL https://raw.githubusercontent.com/Albedo-Space-Corp/claude_code/refs/heads/main/setup_prime_agent.sh)
```

Setup installs only what Prime Agent needs. It installs AWS CLI v2 for your user
under `~/.local` when the CLI is missing or older than 2.9 (no sudo; Linux uses
apt-get only to add `unzip` if it is missing). It writes the same
`prod-it01-bedrock` and `gc-prod-it01-bedrock` SSO profiles as Claude and Codex
setup, signs in to the commercial profile if needed, then runs the Albedo Prime
Agent installer from its release bucket. It does not install Claude Code or
Codex. Windows is not supported by Prime Agent.

## Codex setup

**macOS or Ubuntu/WSL:**
```bash
bash <(curl -fsSL https://raw.githubusercontent.com/Albedo-Space-Corp/claude_code/refs/heads/main/setup_codex.sh)
```

**Windows (PowerShell):**
```powershell
irm https://raw.githubusercontent.com/Albedo-Space-Corp/claude_code/refs/heads/main/setup_codex.ps1 | iex
```

Setup installs missing tools (AWS CLI, Codex, and uv for the configuration helper),
configures the same `prod-it01-bedrock` and `gc-prod-it01-bedrock` SSO profiles as
Claude, and registers the Albedo plugin marketplace. Windows and Ubuntu also install Git when needed;
macOS requires Git (install Apple's Command Line Tools if prompted).
The setup baseline is Codex CLI 0.154.0+ and AWS CLI 2.9.0+; older installations
must be updated before configuration is changed.

Restart Codex or your IDE after setup. Run `codex` and confirm `amazon-bedrock-runtime`
in `/status`. The default model is `us.openai.gpt-6.1-sol` at medium reasoning;
`/model` lists the rest. A model you already selected is kept, so the default
only applies to a fresh configuration.
Browse the Albedo marketplace with `/plugins`.

### Configuring by hand

The installer is the supported path. It also creates the AWS profile the config
below refers to, so if you have never run it, or `setup_ccb.sh` for Claude Code,
add this to `~/.aws/config` first and run
`aws sso login --profile prod-it01-bedrock`:

```ini
[sso-session albedo-commercial]
sso_start_url = https://albedo.awsapps.com/start
sso_region = us-west-2
sso_registration_scopes = sso:account:access

[profile prod-it01-bedrock]
sso_session = albedo-commercial
sso_account_id = 188343044386
sso_role_name = AlbedoBedrockUsers
region = us-west-2
output = json
```

Then in `~/.codex/config.toml`, this is the whole of what Bedrock needs:

```toml
model = "us.openai.gpt-6.1-sol"
model_provider = "amazon-bedrock-runtime"
service_tier = "default"
web_search = "disabled"

[model_providers.amazon-bedrock-runtime.aws]
profile = "prod-it01-bedrock"
region = "us-west-2"
```

**The `model` line is required, and the `us.` prefix is the part that
matters.** Bedrock Runtime serves these models only through US cross-Region
inference profiles. Codex's own default, a bare `gpt-6.1-sol`, fails with
`The provided model identifier is invalid`. A Mantle ID such as
`openai.gpt-6.1-sol`, left over from an older setup, fails with
`Invocation of model ID openai.gpt-6.1-sol with on-demand throughput isn't
supported`. A `global.` ID fails with an explicit deny on `bedrock:InvokeModel`.
Running the installer also fixes it, since it replaces a model Bedrock Runtime
cannot serve. If Codex is already running, restart its background server after
the edit (see below).

The native Bedrock Runtime provider uses commercial Bedrock in `us-west-2` and
your `AlbedoBedrockUsers` role. No OpenAI API key or ChatGPT sign-in is needed.
**Pick only `(US cross-region)` models in `/model`.** Bedrock Runtime serves
models as cross-Region inference profiles, and IAM denies the `(Global)` ones
(`global.openai.*`), so they fail with an access error.
Fast Mode and hosted web search are unavailable on Bedrock Runtime.
See [OpenAI's Bedrock guide](https://learn.chatgpt.com/docs/amazon-bedrock)
for supported features.

When setup changes a Codex config, it restarts the Codex background server
(`codex app-server daemon`) if one is running, which interrupts sessions that use
it. The server reads `config.toml` only when it starts. A server started under an older configuration keeps
offering that configuration's models, and `/model` then writes IDs Bedrock
Runtime rejects. After editing `config.toml` by hand, run
`codex app-server daemon restart`.

Codex isn't available on GovCloud: GovCloud Bedrock serves no GPT-5.6 or GPT-6
models. Setup no longer writes `~/.codex/gov.config.toml` and leaves an existing
one alone; `codex --profile gov` won't work.

Re-run the same installer to update configuration. Existing Codex installs are
kept; use `codex update` to update the CLI. Changed configuration files are backed
up beside the originals. All configuration files are staged before replacement;
if replacement fails, setup restores the original files. If restoration also fails,
the error identifies the backup for manual recovery. Other AWS profiles, Codex instructions, permissions,
MCP servers, and enabled plugins are preserved. Setup replaces the Bedrock provider
and Albedo marketplace entries, turns Fast Mode and web search off, and clears
incompatible model selections. In `config.toml`, an existing `us.openai.*`
selection is kept; ChatGPT, Mantle (`openai.*`), and `global.*` selections are
dropped. A configuration left without a model gets the default above.
`AWS_CONFIG_FILE` and `CODEX_HOME` are honored when set.

If SSO expires, run `aws sso login --profile prod-it01-bedrock`.
If Codex still uses an API key, remove `AWS_BEARER_TOKEN_BEDROCK` from its
environment (including `~/.codex/.env`) and restart it. An explicitly selected
Codex configuration profile can override the defaults written by setup.

## Quick Start (New Users)

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/Albedo-Space-Corp/claude_code/refs/heads/main/setup_ccb.sh)
```

This installs:
- AWS CLI, jq, Claude Code
- AWS SSO profiles for commercial (`prod-it01-bedrock`) and GovCloud (`gc-prod-it01-bedrock`)
- Bedrock configuration in `~/.claude/settings.json`, plus a `claude-gov` launcher
- Albedo plugin marketplace, authenticated with your Bedrock SSO role

After installation:
```bash
claude                # Launch Claude Code
/plugin               # Browse the Albedo plugin marketplace
```

## Update an Existing Setup

Run this if you set up before ~September 2026, or any time you want to pull the latest
configuration. It reconfigures everything without reinstalling Claude Code itself:

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/Albedo-Space-Corp/claude_code/refs/heads/main/update_claude_code.sh)
```

It adds both AWS SSO profiles (migrating older ones to the format that refreshes
credentials silently), installs the GovCloud settings and `claude-gov` launcher, strips
any pinned model ARNs so the `/model` picker shows the full Bedrock catalog, and registers
the plugin marketplace. Your hooks, plugins, and other settings are preserved, and it's
safe to re-run.

**Windows:**
```powershell
irm https://raw.githubusercontent.com/Albedo-Space-Corp/claude_code/refs/heads/main/update_claude_code.ps1 | iex
```

**From inside Claude Code:** once you've run the update above, type `/albedo-update` in any
`claude` or `claude-gov` session to run it again. Start a new session afterwards so the new
settings load.

**Note:** The `claude_bedrock.sh` wrapper still works if you prefer it.

## What's New

**v5.7.0, `/albedo-update`.** Type `/albedo-update` in a `claude` or `claude-gov` session to
update your setup, including new GovCloud models, without looking up the command. Run the
update command above once to get it; after that the command keeps itself current.

**v5.6.0, Fable in GovCloud.** `claude-gov` can now run Claude Fable 5.2: type `/model fable`
in a session. Sessions still start on Opus 5.5, and Fable costs about twice as much, so save it
for the hardest work. AWS keeps Fable prompts and responses for up to 30 days inside GovCloud
for abuse detection, which is why Fable is GovCloud-only; commercial `claude` still blocks it.
Re-run the update script above to pick up the pin.

**v5.5.0, a Haiku tier in GovCloud.** GovCloud finally serves a current Haiku, so
`claude-gov` background tasks no longer run on your primary model. If you already use
`claude-gov`, re-run the update script above to pick up the pin. Commercial is unchanged.

**v5.4.0, marketplace over CodeCommit.** The Albedo plugin marketplace is now an AWS
CodeCommit repository, cloned over HTTPS with your existing `prod-it01-bedrock` SSO role.
Nothing extra to install, no second account, no credential to keep. Model selection and
Bedrock authentication are untouched. If `/plugin` stopped showing Albedo plugins, run the
update script above or the [marketplace setup](#plugin-marketplace-existing-users).

**v5.3.0, GovCloud support.** Setup now adds a GovCloud profile, writes
`~/.claude/gov.settings.json`, and installs a `claude-gov` launcher. Bare `claude` still
runs against commercial Bedrock. See [Commercial vs GovCloud](#commercial-vs-govcloud).

**v5.2.0, native model picker.** Pinned model ARNs are gone; Claude Code's built-in
`/model` picker controls model selection. New models appear automatically when Claude Code
updates, 1M-context variants are selectable, and `settings.json` no longer carries any
model ARNs to maintain.

## Usage

```bash
# Launch Claude Code (uses the model from your last session)
claude

# Resume a conversation
claude --resume

# Launch with a specific model
claude --model opus
claude --model sonnet
claude --model haiku

# Switch models during a session. The picker lists everything available,
# including 1M-context variants
/model
```

### Commercial vs GovCloud

Bare `claude` runs against **commercial** Bedrock (`prod-it01-bedrock`, `us-west-2`). To run
against **GovCloud** Bedrock, setup installs a `claude-gov` launcher:

```bash
claude          # Commercial Bedrock (default)
claude-gov      # GovCloud Bedrock (gc-prod-it01-bedrock, us-gov-west-1)
```

`claude-gov` is `claude --settings ~/.claude/gov.settings.json`, a small settings file that
layers over your normal config (hooks, plugins, and statusline all carry over) and switches
the AWS profile, region, and models to GovCloud. It composes with flags: `claude-gov --resume`.

GovCloud has a smaller catalog (Opus 5.5, Sonnet 5.5, Haiku 5.5, and Fable 5.2); the gov settings
file pins the correct `us-gov.` inference profiles for you, because Claude Code's `/model` picker
resolves some gov aliases to older models or to models GovCloud doesn't serve. Opus and Sonnet get
the 1M-context profiles; GovCloud publishes no 1M Haiku, so `haiku` uses the standard profile.
Fable's context window is 1M natively. Fable is opt-in: pick it with `/model fable`.

> GovCloud access requires the `AlbedoBedrockUsers` role in the GovCloud account, which
> your SSO login grants. If `claude-gov` fails at login, ask in #it-help.

### Windows

Download and run the setup script:
```powershell
Invoke-WebRequest https://raw.githubusercontent.com/Albedo-Space-Corp/claude_code/refs/heads/main/setup_ccb.ps1 -OutFile "$HOME\Downloads\setup_ccb.ps1"
powershell -ExecutionPolicy Bypass -File "$HOME\Downloads\setup_ccb.ps1"
```

## Requirements

- macOS, Linux (Ubuntu/WSL), or Windows 10/11
- AWS SSO access to Albedo's prod-it01 account (plus gc-prod-it01 for GovCloud)
- AlbedoBedrockUsers role permissions

## Plugin Marketplace (Existing Users)

Already have Claude Code set up? Add the Albedo plugin marketplace:

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/Albedo-Space-Corp/claude_code/refs/heads/main/setup-marketplace.sh)
```

**Windows:**
```powershell
irm https://raw.githubusercontent.com/Albedo-Space-Corp/claude_code/refs/heads/main/setup-marketplace.ps1 | iex
```

Then open Claude Code and run `/plugin` → **Update marketplace** to sync plugins.

## Documentation

Full internal documentation lives in the GitLab source repo (`devops/leverages/claude_bedrock`)
and covers the architecture, AWS profile configuration, the model activation process,
troubleshooting, and the IAM policy reference. Ask in #it-help if you need access.

## Support

For issues or questions, contact #it-help or #ai
