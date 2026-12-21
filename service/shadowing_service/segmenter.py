"""Cuts a transcript with word timings into sentence clips.

Pure functions only: the ffmpeg, whisper and VAD work lives in other modules
so the cut decisions can be tested on real recorded timings.

Cut rule: a clip ends at a sentence end or at a pause of PAUSE_CUT_S or more;
a clip longer than MAX_CLIP_S is split at its best interior boundary (sentence
end first, then the longest pause, then a comma, preferring a balanced split);
a clip shorter than MIN_CLIP_S joins the neighbour it is least separated from.
Cuts sit in the middle of the VAD silence between two words, because whisper
word times run into silence and the word gap alone would cut through speech.
"""
from __future__ import annotations

from dataclasses import dataclass

MIN_CLIP_S = 1.5
MAX_CLIP_S = 8.0
LEAD_S = 0.15  # silence kept before the first word of a clip
TAIL_S = 0.30  # silence kept after the last word
PAUSE_CUT_S = 0.6  # a pause this long ends a clip even without punctuation
MIN_SILENCE_S = 0.12  # shorter VAD gaps are breaths inside a phrase
SENTENCE_END = (".", "?", "!")
CLAUSE_END = (",", ";", ":", "—")


@dataclass(frozen=True)
class Word:
    text: str
    start: float
    end: float


@dataclass(frozen=True)
class Clip:
    words: tuple[Word, ...]
    start: float  # clip bounds in the source recording, seconds
    end: float

    @property
    def length(self) -> float:
        return self.end - self.start


@dataclass(frozen=True)
class _Boundary:
    """The gap after a word: where a cut could go."""

    cut: float  # middle of the silence
    quiet_from: float  # the silence runs from here to quiet_to
    quiet_to: float
    pause: float  # VAD silence length
    sentence_end: bool
    clause_end: bool

    @property
    def strength(self) -> float:
        return (self.pause + (10.0 if self.sentence_end else 0.0)
                + (1.0 if self.clause_end else 0.0))


def _silence_between(
    a: Word, b: Word, speech: list[tuple[float, float]]
) -> tuple[float, float]:
    """Longest VAD-silent stretch between the middles of two words, as (from, to).

    Empty (both ends the middle of the word gap) when the VAD heard speech
    throughout, which happens in fast, unbroken reading.
    """
    lo, hi = (a.start + a.end) / 2, (b.start + b.end) / 2
    best = (0.0, 0.0)
    cursor = lo
    for s, e in speech:
        if e <= lo:
            continue
        if s >= hi:
            break
        if s > cursor and s - cursor > best[1] - best[0]:
            best = (cursor, s)
        cursor = max(cursor, e)
    if hi > cursor and hi - cursor > best[1] - best[0]:
        best = (cursor, hi)
    if best[1] - best[0] >= MIN_SILENCE_S:
        return best
    gap = (a.end + b.start) / 2 if b.start > a.end else a.end
    return (gap, gap)


def _boundaries(
    words: list[Word], speech: list[tuple[float, float]]
) -> list[_Boundary]:
    out = []
    for a, b in zip(words, words[1:]):
        lo, hi = _silence_between(a, b, speech)
        out.append(_Boundary(
            (lo + hi) / 2, lo, hi, hi - lo,
            a.text.endswith(SENTENCE_END), a.text.endswith(CLAUSE_END)))
    return out


def _bounds(
    words: list[Word],
    lo: int,
    hi: int,
    boundaries: list[_Boundary],
    duration: float,
) -> tuple[float, float]:
    """Clip bounds for words[lo:hi] given the cuts on either side."""
    first, last = words[lo], words[hi - 1]
    # Padding stays inside the silence on either side, so a clip never starts
    # or ends in the middle of speech the VAD heard.
    if lo > 0:
        b = boundaries[lo - 1]
        start = max(b.cut, min(first.start - LEAD_S, b.quiet_to))
    else:
        start = max(0.0, first.start - LEAD_S)
    if hi < len(words):
        b = boundaries[hi - 1]
        end = min(b.cut, max(last.end + TAIL_S, b.quiet_from))
    else:
        end = min(duration, last.end + TAIL_S)
    return start, end


def segment(
    words: list[Word],
    speech: list[tuple[float, float]],
    duration: float,
) -> list[Clip]:
    """Split `words` into clips; `speech` are sorted VAD speech intervals."""
    if not words:
        return []
    bnd = _boundaries(words, speech)

    def length(lo: int, hi: int) -> float:
        s, e = _bounds(words, lo, hi, bnd, duration)
        return e - s

    def split_score(lo: int, m: int, hi: int) -> float:
        # Among equally strong boundaries prefer the middle, so a long unbroken
        # sentence yields a few phrases rather than one sliver and a long rest.
        left, right = length(lo, m), length(m, hi)
        return bnd[m - 1].strength + min(left, right) / max(left, right)

    cuts = [
        i + 1
        for i, b in enumerate(bnd)
        if b.sentence_end or b.pause >= PAUSE_CUT_S
    ]
    edges = [0, *cuts, len(words)]
    pieces = list(zip(edges, edges[1:]))  # (lo, hi) word index ranges

    changed = True
    while changed:
        changed = False
        for k, (lo, hi) in enumerate(pieces):
            if length(lo, hi) <= MAX_CLIP_S or hi - lo < 2:
                continue
            options = list(range(lo + 1, hi))
            balanced = [
                m for m in options
                if length(lo, m) >= MIN_CLIP_S and length(m, hi) >= MIN_CLIP_S
            ]
            m = max(balanced or options, key=lambda i: split_score(lo, i, hi))
            pieces[k : k + 1] = [(lo, m), (m, hi)]
            changed = True
            break
        if changed:
            continue
        for k, (lo, hi) in enumerate(pieces):
            if length(lo, hi) >= MIN_CLIP_S:
                continue
            choices = []
            if k > 0:
                choices.append((bnd[lo - 1].strength, k - 1))
            if k + 1 < len(pieces):
                choices.append((bnd[hi - 1].strength, k))
            for _, j in sorted(choices):
                a, b = pieces[j], pieces[j + 1]
                if length(a[0], b[1]) <= MAX_CLIP_S:
                    pieces[j : j + 2] = [(a[0], b[1])]
                    changed = True
                    break
            if changed:
                break

    clips = []
    for lo, hi in pieces:
        start, end = _bounds(words, lo, hi, bnd, duration)
        clips.append(Clip(tuple(words[lo:hi]), start, end))
    return clips
