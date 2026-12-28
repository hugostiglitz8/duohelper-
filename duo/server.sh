# DuoDesk: the RustDesk server that a fresh install starts with. For the build
# scripts: `source duo/server.sh`, from the repository's root.
#
# From duo/private/server.sh, which only the owner's repository has. Without that
# file, or with TESTERS=1, no server is built in: the app asks at the start
# (flutter/lib/duo/duo_server.dart). A server that somebody has set stays.
DUO_SERVER='' DUO_SERVER_KEY=''
if [ "${TESTERS:-}" != 1 ] && [ -f duo/private/server.sh ]; then
  . duo/private/server.sh
fi
# src/duo_mac.rs reads these, the phone's Flutter code the two defines.
export DUO_SERVER DUO_SERVER_KEY
DUO_DEFINES="--dart-define=DUO_SERVER=$DUO_SERVER --dart-define=DUO_SERVER_KEY=$DUO_SERVER_KEY"
echo "Built-in RustDesk server: $([ -n "$DUO_SERVER" ] && echo "the owner's" || echo none)"
