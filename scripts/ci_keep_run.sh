#!/bin/bash
# Waits for a run. Starts it again, at most 5 times, but only when every job
# that didn't succeed was cancelled before its first step (no free Mac).
R=repos/mubesso-hue/keyholder/actions/runs/$1
for try in 0 1 2 3 4 5; do
  until [ "$(gh api $R --jq .status 2>/dev/null)" = completed ]; do sleep 45; done
  bad=$(gh api "$R/jobs?per_page=100" --jq '[.jobs[]|select(.conclusion!="success" and .conclusion!="skipped")]|length')
  real=$(gh api "$R/jobs?per_page=100" --jq '[.jobs[]|select(.conclusion!="success" and .conclusion!="skipped")|select(.conclusion!="cancelled" or (.steps|length)>0)]|length')
  echo "$(date -u +%H:%M) try $try: not done $bad, really failed $real"
  [ "$bad" = 0 ] && { echo ALL GREEN; exit 0; }
  [ "$real" != 0 ] && { echo REAL FAILURE; exit 0; }
  [ $try = 5 ] && { echo STILL NO MAC; exit 0; }
  sleep 60; gh api -X POST $R/rerun-failed-jobs >/dev/null && echo restarted; sleep 30
done
