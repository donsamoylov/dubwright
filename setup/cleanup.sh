#!/bin/zsh
# Dubwright cleanup agent (started by launchd when the app bundle path changes).
# If the app is gone for good, move the shared models folder to the Trash and remove this agent.
# Args: app path, models folder, launchd label, plist path, bundle id. Nothing is deleted, only moved to the Trash.
APP=$1 MODELS=$2 LABEL=$3 PLIST=$4 BID=$5
DELAY=${DUBWRIGHT_CLEANUP_DELAY:-120}
log() { print -r -- "$(date '+%F %T') $*" }
sleep $DELAY                                   # a rebuild or a move to another folder takes a moment
[[ -d $APP ]] && exit 0                        # still there (rebuilt / restored)
for f in ${(f)"$(mdfind "kMDItemCFBundleIdentifier == '$BID'" 2>/dev/null)"}; do
  [[ $f == */.Trash/* || ! -d $f ]] && continue
  log "app found at $f, keeping models"; exit 0   # moved, not deleted: the next launch re-points the agent
done
to_trash() {
  [[ -e $1 ]] || return 0
  if [[ -x /usr/bin/trash ]]; then /usr/bin/trash "$1" && return 0; fi
  mv "$1" ~/.Trash/"${1:t} $(date +%Y%m%d_%H%M%S)"
}
log "app deleted ($APP): moving $MODELS to the Trash"
to_trash "$MODELS"
to_trash "$PLIST"
to_trash "${0:A:h}"                            # this script's folder (Application Support/Dubwright)
launchctl bootout gui/$UID/$LABEL 2>/dev/null
exit 0
