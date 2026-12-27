#!/bin/zsh
# Opens the installed W1dget like a new user would, several times, and fails if it crashes.
# Clears the update preferences meanwhile, so Sparkle asks its question on the second launch.
set -uo pipefail
id=com.beg1nner.w1dget.app
quit() { osascript -e "quit app id \"$id\"" 2>/dev/null; sleep 1.5; pkill -f '/Applications/W1dget.app/Contents/MacOS/W1dget$'; sleep 0.5; }
answer=$(defaults read $id SUEnableAutomaticChecks 2>/dev/null)
restore() { [[ -n "$answer" ]] && defaults write $id SUEnableAutomaticChecks -int "$answer"; }
trap restore EXIT
quit
for key in SUHasLaunchedBefore SUEnableAutomaticChecks SULastCheckTime; do defaults delete $id $key 2>/dev/null; done
for launch in 1 2 3 4; do
  if [[ $launch == 4 ]]; then open -g "w1dget://"; else open -g /Applications/W1dget.app; fi
  sleep 5
  pgrep -f '/Applications/W1dget.app/Contents/MacOS/W1dget$' >/dev/null || { echo "launch $launch: crashed"; exit 1; }
  echo "launch $launch: ok"
  quit
done
