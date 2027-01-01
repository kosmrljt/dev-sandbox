#!/bin/bash
# example — for your own service: copy it to datalab_own/services/NAME.sh, where NAME is the
# command. The next start has it, no build is needed:
#   NAME             start it in the background and print its address
#   NAME stop | log -f | url | status
#   NAME hello Ana   a command of your own: any other function below
# More about hooks: bgrun help
# To open it on the host: bind it to 0.0.0.0 here, and publish the port at the end of datalab.sh

PORT="${EXAMPLE_PORT:-8000}"

# required: the program, in the foreground
run() { exec python3 -m http.server "$PORT" --bind 127.0.0.1; }

# optional: succeeds when the program answers (start waits for it)
ready() { curl -fsS -m 2 --noproxy '*' "$(url)"; }

# optional: its address
url() { echo "http://127.0.0.1:$PORT"; }

hello() { echo "Hello, $1"; }

"${@:-run}"
