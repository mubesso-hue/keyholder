# Handoff: Keyholder, 28 December 2026

For the session that continues this work. `README.md` has the technical and
release notes, `PLAN.md` how the app works, `store/app-store.md` the App Store
answers. This file has what is only in the old conversation (cloud session
"Keyholder App Store launch plan"). No key or password is in it: the repository
is public.

## Where things stand

- The goal is the App Store. Marc Besso publishes it as an individual in France.
  He submits when he says so ("We can always launch later"). **Nothing is
  submitted.** Version 1.0 is Prepare for Submission, manual release, still
  with build 22.
- Newest build: **41** (Testers and Friends, with the habit test). Build 40 is
  the same without it.
- **"Give time" is coded** (1841b61, on `claude/adoring-planck-11vcsa`) and in no
  build yet:
  - The page of someone whose key you hold has "Time from you", what's left of it,
    and a Give time button, where the daily allowance and Change were. Give time is
    in the three-dot menu too.
  - A keyholder can't change the allowance any more, only approve or refuse. The
    locked person lowers it or turns it off alone, and asks for more or to have
    it back.
- The month's colours in Statistics (fea0a95) are in no build yet either.
- Checks of 1841b61: compile passed, simulator tests passed (36 run, 12 skipped,
  0 failures), server tests passed. Pictures (run 52393710827): English at large
  text looks right; normal English and both French sets were waiting for a free
  Mac at GitHub.

## Next steps, in order

1. **Build 42, for the Friends group only.** Marc asked for it on 28 December. It
   had not started when this was written. The job is in the next section.
2. **Look at the French pictures** of the key page (`pages/fr/key*.jpg` and
   `pages/fr-large/key*.jpg` on the `ci-logs` branch). If they never arrived, ask
   for them again (see Checks).
3. **With build 42 out, ask Marc for his OK**, then put both live:
   - `supabase/migrations/0031_allowance_is_theirs.sql`: the server refuses a
     change by the keyholder. In builds up to 41, Change then shows an error.
   - The website sentences, on `claude/site-preview` (2b0f0bf and 7f26250). Merge
     that branch into `claude/adoring-planck-11vcsa` and push. He has been told
     what they say; he hasn't said yes yet.
4. **Two things to try on a phone, by hand.** Marc said he didn't know what to
   check, so give him steps. Not answered yet:
   - Ask for 5 minutes, swipe Keyholder away, the keyholder says yes, open a
     blocked app without opening Keyholder. The page over it should say how much
     time there is, and its button should open the app.
   - Settings, Daily allowance: ask for one, and the keyholder gets a request.
   - Giving 5 minutes works: seen on the server on 28 December.
5. **Ask whether he sent Apple's request** (Family Controls, Distribution) for
   `com.keyholder.app.notification`. The text is in
   `store/family-controls-request.md`. Once granted, turn on `OPENS_APPS` as
   `ios/project.yml` says above `KeyholderNotification`, and try it on a phone.
6. **For the App Store:** a build without the habit test, from
   `claude/adoring-planck-11vcsa`, attached to version 1.0 in place of build 22.
   Any build without the habit test deletes its results the first time it opens,
   so upload a build with it right after, to be the newest in TestFlight.
7. Submit with the subscription group and the three products, **only when Marc
   says so**.

Only Marc can do: the DAC7 form (App Store Connect, Business), the go to submit,
and pressing Release. Launch day: `appStoreUrl` in `site/config.js`
(`https://apps.apple.com/app/id6829278184`) and the Smart App Banner, change the
review code, make the repository private.

## The job for build 42

Give this to a session that runs on the Mac mini:

```text
Please make one TestFlight build of Keyholder, number 42, for my Friends group only. It is not for the App Store.

FIRST
- Check that your commands run on the Mac mini (Marcs-Mac-mini), with Xcode and the App Store Connect key. If they don't, stop and tell me. Don't build anywhere else.
- Work only in a separate clone under /private/tmp. Never touch the main folder /Users/marcbesso/Developer/keyholder. Use the scripts in /private/tmp/keyholder-build41 and /private/tmp/keyholder-build4041 as templates.
- Never print the App Store Connect key.

CODE
- New branch testflight/build42-habit, starting from testflight/build41-habit (c7eefd5).
- Cherry-pick these three commits from claude/adoring-planck-11vcsa, in this order: 6a809bb, fea0a95, 1841b61.
- In a trial, only README.md conflicted. Keep build 41's README and add a short paragraph about build 42.
- Check that the changes in ios/, supabase/ and scripts/ are identical to the ones between 780e1c3 and 1841b61. If any other file conflicts or differs, stop and tell me.
- Push only that new branch. Build number 42.
- The "Habit test (TestFlight)" text MUST be in the app: this build keeps the habit test and its results.
- Don't change anything in Supabase. Migration 0031 is not live yet, and that is on purpose.

TESTS, before the upload
- All unit tests pass, at least 161.
- Screen tests: no failures, at least 28 passed, including testGiveTimeIsOnThePage and testItSaysWhatIsLeft in KeyPageUITests.
- If anything fails, stop before uploading and tell me.

UPLOAD
- Archive, upload, and wait until build 42 is VALID.
- Testers gets it automatically. Add it to Friends too, and send it to Apple's beta review if Apple asks for that.
- "What to Test": "Includes the habit test and keeps its results. 1) Open the page of someone whose key you hold: Give time is now right there, with what's left of the time you gave. 2) You can no longer change their daily allowance: they ask, and you approve or say no. 3) Statistics: the month goes from green to light green, yellow and red."

LEAVE ALONE
- Version 1.0 stays as it is, with build 22. Don't attach a build to it, and never use "Add for Review" or "Submit for Review" on it.

REPORT BACK
- The commit, build id, processing state, groups, beta review state, unit and screen test counts, and any new warnings in our files.
```

Afterwards, add 42 to the table of builds in `README.md`.

## The Mac

- A cloud session can't send messages to a session on Marc's Mac. It is refused
  (`elevated_session_untrusted_device`) and can't be switched on, whatever Remote
  Control says. Reading such a session worked for some and not for others. Work
  from a session that runs on the Mac mini, or give Marc text to paste there.
- A session in the cloud never runs build commands on the Mac itself: Marc asked
  for the whole job to go to a session on the Mac in one message. He doesn't want
  to approve commands one by one, so that session should be in auto mode.
- `/Users/marcbesso/Developer/keyholder` is on another session's branch
  (`claude/scene-motion`). Never check out, merge or rebase there. Use a separate
  clone.
- Never open or print the App Store Connect key. The build scripts already use it.

## How Marc wants to work

- Plain words, short answers, French time. He doesn't write code.
- Show a picture of a change to the screens and get his yes before coding it.
- Ask before anything goes live: database changes, `send-push` and the other
  functions, the website. Reading is fine.
- Every push to `claude/adoring-planck-11vcsa` puts `site/` live, so website
  changes go to `claude/site-preview` first.
- Develop on `claude/adoring-planck-11vcsa`. No pull request unless he asks.
- Never submit, buy anything, or enter bank or tax details. In App Store Connect,
  change only what he asked for, and Save only.
- His address, email and phone stay private. `publisherAddress` stays empty.
- New features must not change how Keyholder works today.

## Decisions to keep

- Prices: $1.99 / 1,99 € a month, $19.99 / 19,99 € a year, $49.99 / 49,99 € for
  life. The paywall comes at the final Lock and at Renew. Holding a key is free.
- English and French. In French: vous, "keyholder" stays, the allowance is
  "quota".
- The words are "Stop holding their key", not "hand back".
- Given time is spent after the daily allowance, only while blocked apps are in
  use, and ends at midnight. Websites stay blocked for the whole lock.
- Switching keyholders: 7 days once the keyholder agrees or stops holding, with a
  reminder a day before. The keyholder never learns who is next, and the new one
  never learns who was before. Never put their ids in switch events.
- The App Store version has no habit test. It lives on in its own TestFlight
  builds. Its first message comes on 29 December at 18:30 at the earliest.
- Dropped: a reason on requests, "Take it back". For later: messages or GIFs when
  asking, lending a key for a few days. Text growth is capped; change it only if
  he asks.

## Not proven on a phone yet

Given time ending by itself, the notification helper, a request for more
allowance, switching keyholders and its deadlines with real notifications, a
widget updating while a blocked app is in use, the statistics page, the "said no"
note.

Known and left as is: the tour bubble covers the first row on step 5 at large
text; "30 of 45 min left" wraps at large text; French dates say "1 janvier";
starting then cancelling an emergency unlock cancels a keyholder's request to
stop (`agents/handed-back-key`, another session's branch, is about that); the
daily allowance has no second check by the clock, given time does.

## Checks

- Tests: `gh api -X POST repos/mubesso-hue/keyholder/actions/workflows/ios.yml/dispatches -f ref=claude/adoring-planck-11vcsa`,
  and the same with `supabase.yml`. A push alone starts none on this branch.
- Pictures of the pages: add `-F 'inputs[pages]=true' -f 'inputs[only]=testPages'`.
  They land on `ci-logs` under `pages/en`, `fr`, `en-large` and `fr-large`.
- GitHub often has no free Mac and cancels a job before its first step.
  `scripts/ci_keep_run.sh <run id>` waits and starts those again, never a real
  failure.
- Server tests: `scripts/test_schema.sh` on an empty Postgres 16.
- Supabase: migrations 0001 to 0030 are live, 0031 is not. `send-push` is at
  version 23, `billing-sync` and `revenuecat-webhook` at 4. When deploying, import
  `./_shared/…` where the repository has `../_shared/…`.
- After changing the website's .js or .css: `python3 scripts/site_versions.py`.
