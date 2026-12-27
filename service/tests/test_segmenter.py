"""Intent (captain, SCS-3 processing-service): "splits speech into sentence clips of
about 1.5 to 8 seconds at sentence ends and pauses using voice-activity detection",
with "clip-boundary tests on that recording". The approved plan for clearer
practice lowered the longest clip to 5 seconds, so a sentence is short enough to
say back.

Fixture: word timings from faster-whisper and speech intervals from its Silero VAD
for the real 10:11 LibriVox reading of the Declaration of Independence
(tests/fixtures/declaration_timings.json). Nothing here is synthetic.
"""
import json
from pathlib import Path

import pytest

from shadowing_service.segmenter import Word, segment

FIXTURE = Path(__file__).parent / "fixtures" / "declaration_timings.json"


@pytest.fixture(scope="module")
def recording():
    d = json.loads(FIXTURE.read_text(encoding="utf-8"))
    words = [Word(w["text"], w["start"], w["end"]) for w in d["words"]]
    speech = [tuple(v) for v in d["vad"]]
    return words, speech, d["duration"]


@pytest.fixture(scope="module")
def clips(recording):
    words, speech, duration = recording
    return segment(words, speech, duration)


def test_every_clip_is_between_1_5_and_5_seconds(clips):
    lengths = [c.length for c in clips]
    assert min(lengths) >= 1.5
    assert max(lengths) <= 5.0


def test_clips_cover_each_word_once_in_order(recording, clips):
    words, _, _ = recording
    assert [w for c in clips for w in c.words] == words


def test_clips_are_ordered_and_do_not_overlap(recording, clips):
    _, _, duration = recording
    assert clips[0].start >= 0 and clips[-1].end <= duration
    for a, b in zip(clips, clips[1:]):
        assert a.end <= b.start + 1e-9


def test_no_clip_edge_cuts_through_a_spoken_word(recording, clips):
    words, speech, _ = recording

    def heard(t):
        return any(s + 0.005 < t < e - 0.005 for s, e in speech)

    # Whisper sometimes stretches a word across silence (a 0.64 s "For" that
    # starts 0.77 s before the VAD hears it), so an edge inside a word's span is
    # fine when the VAD hears nothing there; 20 ms of slack for word edges.
    for c in clips:
        for edge in (c.start, c.end):
            for w in words:
                inside = w.start + 0.02 < edge < w.end - 0.02
                assert not (inside and heard(edge)), (edge, w)


def test_every_sentence_end_is_a_clip_end(clips):
    for c in clips:
        for w in c.words[:-1]:
            assert not w.text.endswith((".", "?", "!")), f"clip runs on past {w.text!r}"


def test_a_clip_edge_inside_vad_speech_only_where_the_reader_never_paused(recording, clips):
    words, speech, _ = recording

    def silent(t):
        return not any(s + 0.005 < t < e - 0.005 for s, e in speech)

    for a, b in zip(clips, clips[1:]):
        if silent(a.end) and silent(b.start):
            continue
        # The VAD heard speech right across the cut, so the only place left is
        # the gap between the two words: that is where the cut must be.
        last, first = a.words[-1], b.words[0]
        assert a.end >= last.end - 0.02 and b.start <= first.start + 0.02


def test_a_vad_pause_of_0_6_seconds_is_a_cut_unless_it_would_leave_a_sliver(recording, clips):
    words, speech, _ = recording
    pauses = 0
    for (_, gap_start), (gap_end, _) in zip(speech, speech[1:]):
        if gap_end - gap_start < 0.6:
            continue
        pauses += 1
        for c in clips:
            if c.start < gap_start and gap_end < c.end:
                # The pause sits inside a clip: a cut there would leave a
                # piece under 1.5 s, which is merged away.
                assert min(gap_start - c.start, c.end - gap_end) < 1.5, (
                    f"pause {gap_start:.2f}-{gap_end:.2f} not cut")
    assert pauses >= 5  # the reading has real pauses, or this test proves nothing


def test_a_long_unbroken_sentence_is_split_into_phrases_at_commas(recording):
    words, speech, duration = recording
    # The opening sentence runs 28 s with no pause the VAD can hear.
    start = next(i for i, w in enumerate(words) if w.text == "When,")
    end = next(i for i, w in enumerate(words) if w.text == "separation.")
    pieces = segment(words[start : end + 1], speech, duration)
    assert len(pieces) >= 4
    assert max(c.length for c in pieces) <= 5.0
    assert pieces[0].words[-1].text == "events,"
    at_comma = sum(c.words[-1].text.endswith(",") for c in pieces[:-1])
    assert at_comma >= (len(pieces) - 1) / 2
