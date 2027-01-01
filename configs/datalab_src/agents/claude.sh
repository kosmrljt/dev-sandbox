# shellcheck shell=bash disable=SC2034
# Claude Code. Also the example for your own agent: copy it to datalab_own/agents/NAME.sh,
# where NAME is the command. The next start has it, no build is needed.
#   DIRS       directories in the home of the sandbox that must stay: login, settings
#   install()  runs in the sandbox at first use; must put the command into ~/.local/bin
#   before()   runs before every start: settings for this agent only
DIRS=(.claude)
install() { curl -fsSL https://claude.ai/install.sh | bash; }
before()  { git_as "Claude Code"; }
