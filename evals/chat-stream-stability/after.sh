#!/bin/bash
# Incremental follow-up to the completed main/candidate comparison.
set -euo pipefail
cd "$(dirname "$0")/../.."
[ "${OPAL_FARM_WORKER:-}" = 1 ] || exit 2
base=${1:?main revision}
out=${OPAL_FARM_OUT:?}
projection="$out/main-source"
for job in "${@:2}"; do
  previous="$HOME/.local/state/opal-farm/work/fast-apps/farm-$job"
  for kept in "$previous/out" "$previous"; do
    if [ -d "$kept/main-source/.build" ] && [ "$(cat "$kept/main-commit.txt" 2>/dev/null)" = "$base" ]; then
      projection="$kept/main-source"
      break 2
    fi
  done
done
if [ ! -f "$projection/Package.swift" ]; then
  mkdir -p "$projection"
  git archive "$base" Package.swift Sources Resources Tests/MailCoreFakes Tests/MailCoreTests \
    Tests/OpalTests/ChatMotionTests.swift Tests/OpalTests/ChatLiveTests.swift Tests/OpalTests/ChatTests.swift \
    Tests/OpalTests/ChatProblemTests.swift Tests/OpalTests/ResultCardTests.swift | tar -x -C "$projection"
fi
mkdir -p "$projection/Tests/OpalTests"
cp Tests/OpalTests/ChatStreamStabilityTests.swift Tests/OpalTests/TestScreen.swift "$projection/Tests/OpalTests/"
cp Sources/Opal/ChatTranscript.swift "$projection/Sources/Opal/ChatTranscript.swift"
git rev-parse "$base" > "$out/main-commit.txt"
shasum -a 256 Sources/Opal/ChatTranscript.swift Tests/OpalTests/ChatStreamStabilityTests.swift > "$out/source-sha256.txt"
(cd "$projection" && CHAT_STABILITY_PHASE=after OPAL_PROBE=chat-stability-after OPAL_HISTORY=own swift test --jobs 2 --filter 'ChatStreamStabilityTests|ChatMotionTests|ChatLiveTests|ChatTests|ChatProblemTests|ResultCardTests') 2>&1 | tee "$out/after-tests.log"
python3 - "$out" <<'PY'
import json, pathlib, sys
out=pathlib.Path(sys.argv[1])
log=(out/'after-tests.log').read_text(errors='replace')
for name in ('cardsStayAtTheirFinalPositionWhileKnownTextIsWrittenOut', 'acknowledgingTheSentMessageKeepsTheSameTypingView', 'resultCardsWaitForTheFinalBubble'):
    assert 'Test '+name+'() passed' in log, 'native check skipped or failed: '+name
(out/'followup.json').write_text(json.dumps({'candidate_passed': True, 'main_commit': (out/'main-commit.txt').read_text().strip(), 'baseline_job': '0f0911b6b09d47bc', 'scope': 'incremental follow-up; same actual main projection plus ChatTranscript.swift'},indent=2)+'\n')
PY
