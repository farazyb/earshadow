# Today's session and spaced review

## Today's session

Start practice on Today runs for 5, 10 (default) or 20 minutes of playing time, pauses left out, across every pack. It takes the sentences due today first, the most overdue first, then new ones in pack order. When the time is up the turn in progress is finished, no new sentence is started, and the app says and shows the result: sentences passed, minutes, how many come back tomorrow and the hardest word. It also ends when the list runs out. The home-screen shortcut starts the same session; with nothing due it says so and starts nothing.

With scoring on, every sentence in the session has to be passed again, or skipped, however often it was passed before (`docs/scoring.md`). A skipped sentence does not come round again in the session; it returns tomorrow.

Practise this pack, on a pack's own screen, has no time limit. It runs the pack in order from where it was left, leaves out what is already passed and comes back to skipped sentences at the end.

## When a sentence comes back

A passed sentence returns after 1, 3, 7 and then 21 days. A pass within two tries on its day moves it one step up; a pass on the third try or later, or a skip, puts it back to 1 day. After the pass that follows the 21-day wait it is done and does not return. A pass before the sentence is due, as when a pack is replayed, changes nothing. A sentence practised and not yet passed stays due.

Without scoring, in Hear yourself and Just repeat alike, there are no tries: Next after at least one full play is a pass, Next before that is not, and Skip is a skip.

Sentences passed before there was a schedule count as passed and return over the following seven days.

A sentence is new while it has never been practised: no full play with a turn, no pass and no skip. A new sentence is introduced before its first round (`docs/understand-first.md`).

The schedule lives in the app's preferences, one JSON entry per pack (`review.<pack>`), as `[step, due day, done, tries, day of those tries]` per sentence.

## Practice history

`history.jsonl` in the app's private storage holds one line per try: the time, pack, sentence, seconds of practice, and when the try was scored its three marks and, for a miss, the unclear word. It holds no sound and no key, is left out of Android backups with the rest of the app's data, and goes when the app is removed. A try is one full play with the learner's turn after it; a play cut off before its end is not one.

## Progress

Progress counts from the history:

- Practice time for today and the six days before, a bar per day. It is the seconds of the logged tries, so cues and the time between turns are not in it, and the figure is lower than the length of the sessions.
- The five words most often named unclear, over the whole history, the latest of equals first. A word counts only while the sentence it was named on is on the phone and holds it.

Sentences passed is the count of mastered sentences, as Packs shows it; the history does not record passes. An empty history shows one sentence and Start practice. Without scoring (Just repeat, or no key) one sentence says the words need Scored practice.

Practise these words runs every sentence holding one of the five words as a session of the length chosen on Today: first those a word was missed on, then by the harder word, then pack order. It ends and is gated like Today's session, and Carry on on its result runs the same sentences again.
