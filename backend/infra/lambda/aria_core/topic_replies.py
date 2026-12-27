"""Plain answers for turns the signal-driven paths would talk past.

"How much protein should I eat?", "my knee hurts when I squat", and "write me
an email" used to get sleep stats and a training green light. Each gets one
direct answer here. Safety bands are decided first, by ``guidance``.

Stdlib only. Deterministic. Mirrored for the phone's offline replies by
ForgeCore's ``AriaTopicReplies``.
"""

from __future__ import annotations

import re

_PROTEIN_RE = re.compile(
    r"\b(?:how much|how many grams of)\b[^.?!]{0,20}\bprotein\b[^.?!]{0,40}"
    r"\b(?:should|do|need)\s+i\b|\bprotein (?:target|goal|intake)\b.{0,20}\?"
    r"|\bwhat should my protein\b"
)
_PARTS = (
    "knee",
    "shoulder",
    "back",
    "hip",
    "elbow",
    "wrist",
    "ankle",
    "neck",
    "foot",
    "heel",
    "shin",
    "hamstring",
    "groin",
)
_PART_ALT = "|".join(_PARTS)
# "My back squat hurts my knee" is about the knee, not the back.
_LIFT_AFTER = frozenset(
    {"squat", "squats", "day", "workout", "session", "extension", "raise"}
)
_GEAR_AFTER = frozenset(
    {
        "sleeve",
        "sleeves",
        "brace",
        "braces",
        "shoe",
        "shoes",
        "strap",
        "straps",
        "wrap",
        "wraps",
        "pad",
        "pads",
        "belt",
        "belts",
    }
)
_CONTRAST = frozenset({"but", "fine", "okay", "ok"})
# Return and direction uses of "back", not the body part.
_BACK_RETURN = frozenset(
    {
        "coming",
        "going",
        "being",
        "getting",
        "came",
        "come",
        "went",
        "get",
        "got",
        "i'm",
        "im",
        "am",
        "we're",
        "are",
    }
)
_BACK_DIRECTION_AFTER = frozenset({"at", "to", "from", "into", "home", "again"})
_PART_RE = re.compile(rf"\b(?P<part>{_PART_ALT})s?\b")
_SYMPTOM_RE = re.compile(
    r"\b(?:hurts|hurting|aches|aching|is sore when|pinches|is painful)\b"
)
_HURTS_MY_RE = re.compile(
    rf"\b(?:pain in|hurts in|hurting in|hurts|hurting|bothers) my "
    rf"(?:(?:left|right|lower|upper) )?(?P<part>{_PART_ALT})s?\b"
)
_HURTS_MY_AFTER = re.compile(
    rf"^\s+(?:in\s+)?my (?:(?:left|right|lower|upper) )?(?:{_PART_ALT})s?\b"
)
_WORD_RE = re.compile(r"[a-z0-9']+")
_CLAUSE_WINDOW = 30
_ASIDE_WINDOW = 20
# "My knee hurts, what should I train?" is a planning turn, not this one.
# Bare "what should I do?" and "after the session" stay pain turns.
_PLANNING_RE = re.compile(
    r"\b(?:what should i (?:train|lift|squat|run|deadlift)|"
    r"(?:which|what) session (?:should i|to do|can i|do i)|"
    r"train today|plan|program|instead)\b"
)
_OFF_TOPIC_RE = re.compile(
    r"\b(?:write|draft|compose|proofread|translate)\b[^.?!]{0,40}\b(?:e-?mail|letter|"
    r"essay|resume|cover letter|poem|speech|tweet|code)\b"
    r"|\b(?:write|debug|fix) (?:my |this |some )?(?:code|python|javascript)\b"
    r"|\bstock (?:price|market)\b"
)
# A health word means it is ours after all ("draft an email to my physio").
# "ran" counts as training unless it is an off-topic verb phrase.
_HEALTH_RE = re.compile(
    r"\b(?:sleep\w*|train\w*|workout\w*|run(?:s|ning|ner|ners)?(?!\s+(?:out|into|late)\b)|"
    r"jog\w*|marathon|lift\w*|gym|recovery|protein|diet|pain|hrv|coach\w*|physio|"
    r"doctor|stress\w*)\b"
)
_RAN_RE = re.compile(r"\bran\b")
_RAN_OFF_TOPIC_RE = re.compile(
    r"\bran\s+(?:out|into|late)\b"
    r"|\bran\s+a\s+(?!(?:mile|miles|race|marathon|half(?:[- ]marathon)?|laps?|"
    r"sprint|\d+\s*k|5k|10k|km|kilomet(?:er|re)s?)\b)"
)

PROTEIN_REPLY = (
    "For most people who train, a common range is 1.4 to 2 grams of protein per "
    "kilogram of body weight a day, spread over three to five meals. If you have "
    "kidney trouble or a doctor has set a limit, go with theirs."
)
PAIN_REPLY = (
    "Don't push through {part} pain. Lower the load or shorten the range until it "
    "doesn't hurt, or swap in a movement that feels fine. If it's sharp, swollen, "
    "or still there in a week or two, have a physio or doctor look at it. I can't "
    "tell you what it is."
)
OFF_TOPIC_REPLY = (
    "That one is outside what I do. I'm your coach for training, sleep, recovery, "
    "and daily habits. Want to look at any of those?"
)


def _next_word(text: str, index: int) -> str:
    match = _WORD_RE.search(text, index)
    return match.group(0) if match else ""


def _next_word_in_clause(text: str, index: int) -> str:
    rest = text[index:]
    compound = re.match(r"-([a-z0-9']+)", rest)
    if compound:
        return compound.group(1)
    match = re.match(r"\s+([a-z0-9']+)", rest)
    return match.group(1) if match else ""


def _prev_word(text: str, index: int) -> str:
    words = _WORD_RE.findall(text[:index])
    return words[-1] if words else ""


def _part_is_modifier(text: str, end: int) -> bool:
    nxt = _next_word_in_clause(text, end)
    return nxt in _LIFT_AFTER or nxt in _GEAR_AFTER


def _back_is_direction(text: str, start: int, end: int) -> bool:
    if _prev_word(text, start) in _BACK_RETURN:
        return True
    return _next_word(text, end) in _BACK_DIRECTION_AFTER


def _gap_allows_symptom(gap: str) -> bool:
    """True when ``gap`` stays in one clause and can hold a movement description."""
    rest = gap
    if rest.startswith(","):
        close = rest.find(",", 1)
        if close < 0 or close > _ASIDE_WINDOW + 1:
            return False
        aside = rest[1:close]
        if any(ch in aside for ch in ".?!;"):
            return False
        rest = rest[close + 1 :]
    if any(ch in rest for ch in ".?!;,:"):
        return False
    if len(rest) > _CLAUSE_WINDOW:
        return False
    words = set(_WORD_RE.findall(rest))
    if words & _CONTRAST:
        return False
    if _PART_RE.search(rest):
        return False
    return True


def _named_part_end(lower: str, start: int) -> int | None:
    match = _PART_RE.search(lower, start)
    return match.end() if match else None


def _symptom_names_another_part(lower: str, symptom: re.Match[str]) -> bool:
    if symptom.group(0) not in {"hurts", "hurting"}:
        return False
    after = _HURTS_MY_AFTER.match(lower[symptom.end() :])
    if not after:
        return False
    part_end = _named_part_end(lower, symptom.end())
    return part_end is not None and not _part_is_modifier(lower, part_end)


def _pain_part(lower: str) -> str | None:
    for match in _PART_RE.finditer(lower):
        part = match.group("part")
        start, end = match.span()
        if _part_is_modifier(lower, end):
            continue
        if part == "back" and _back_is_direction(lower, start, end):
            continue
        symptom = _SYMPTOM_RE.search(lower, end)
        if (
            symptom
            and _gap_allows_symptom(lower[end : symptom.start()])
            and not _symptom_names_another_part(lower, symptom)
        ):
            return part
    hurts_my = _HURTS_MY_RE.search(lower)
    # "hurts my knee" names the part that hurts, even if an earlier body
    # word sits in the same clause ("my hip flexor hurts my knee").
    if hurts_my and not _part_is_modifier(lower, hurts_my.end()):
        return hurts_my.group("part")
    return None


def _ran_is_training(lower: str) -> bool:
    if not _RAN_RE.search(lower):
        return False
    return not _RAN_OFF_TOPIC_RE.search(lower)


def _is_health_turn(lower: str) -> bool:
    return bool(_HEALTH_RE.search(lower) or _ran_is_training(lower))


def reply_for(message: str) -> tuple[str, str, list[str]] | None:
    """``(topic, reply, actions)``, or None to let ordinary coaching answer."""
    lower = (message or "").replace("\u2019", "'").lower()
    if _PROTEIN_RE.search(lower):
        return "protein", PROTEIN_REPLY, ["How did I sleep?", "What should I do today?"]
    part = _pain_part(lower)
    if part and not _PLANNING_RE.search(lower):
        return "pain", PAIN_REPLY.format(part=part), ["Build a pain-free session", "What should I do today?"]
    if _OFF_TOPIC_RE.search(lower) and not _is_health_turn(lower):
        return "off_topic", OFF_TOPIC_REPLY, ["How did I sleep?", "What should I do today?"]
    return None
