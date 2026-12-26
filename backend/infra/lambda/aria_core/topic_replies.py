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
    r"\b(?:should|do|need)\b|\bprotein (?:target|goal|intake)\b.{0,20}\?"
    r"|\bwhat should my protein\b"
)
_PARTS = (
    "knee|shoulder|back|hip|elbow|wrist|ankle|neck|foot|heel|shin|hamstring|groin"
)
# "My back squat hurts my knee" is about the knee, not the back.
_NOT_A_LIFT = r"(?!\s+(?:squat|squats|day|workout|session|extension|raise)\b)"
# Nothing between a part and its symptom may name another part or turn the
# sentence around ("my knee is fine but my shoulder hurts").
# A comma is crossed only by a closed aside ("my knee, the left one, hurts").
_WORD = rf"(?:(?!\b(?:{_PARTS}|but|fine|okay|ok)s?\b)[^.?!,;])"
_SAME_CLAUSE = rf"(?:,{_WORD}{{0,20}},)?{_WORD}{{0,20}}"
# Bare "back" is also a direction ("coming back hurts"), so without "my",
# "lower" or "upper" it counts only where it opens a clause.
_NOT_A_DIRECTION = (
    r"(?:(?<=my )|(?<=lower )|(?<=upper )|(?<![^.?!,;] )(?<!\w)|(?<=\band )|(?!back))"
)
_PAIN_RE = re.compile(
    rf"\b(?:my )?(?:(?:left|right|lower|upper) )?"
    rf"{_NOT_A_DIRECTION}(?P<part>{_PARTS})s?\b{_NOT_A_LIFT}"
    rf"{_SAME_CLAUSE}\b(?:hurts|hurting|aches|aching|is sore when|pinches|is painful)\b"
    rf"|\b(?:pain in|hurts in|hurting in|hurts|hurting|bothers) my "
    rf"(?:(?:left|right|lower|upper) )?"
    rf"(?P<part2>{_PARTS})s?\b{_NOT_A_LIFT}"
)
# "My knee hurts, what should I train?" is a planning turn, not this one.
_PLANNING_RE = re.compile(r"\b(?:what should|plan|program|session|train today|instead)\b")
_OFF_TOPIC_RE = re.compile(
    r"\b(?:write|draft|compose|proofread|translate)\b[^.?!]{0,40}\b(?:e-?mail|letter|"
    r"essay|resume|cover letter|poem|speech|tweet|code)\b"
    r"|\b(?:write|debug|fix) (?:my |this |some )?(?:code|python|javascript)\b"
    r"|\bstock (?:price|market)\b"
)
# A health word means it is ours after all ("draft an email to my physio").
_HEALTH_RE = re.compile(
    r"\b(?:sleep\w*|train\w*|workout\w*|run(?:s|ning|ner|ners)?(?!\s+(?:out|into)\b)|ran(?!\s+(?:out|into|late|a)\b)|jog\w*|marathon|"
    r"lift\w*|gym|recovery|protein|diet|pain|hrv|coach\w*|physio|doctor|stress\w*)\b"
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


def reply_for(message: str) -> tuple[str, str, list[str]] | None:
    """``(topic, reply, actions)``, or None to let ordinary coaching answer."""
    lower = (message or "").replace("\u2019", "'").lower()
    if _PROTEIN_RE.search(lower):
        return "protein", PROTEIN_REPLY, ["How did I sleep?", "What should I do today?"]
    pain = _PAIN_RE.search(lower)
    if pain and not _PLANNING_RE.search(lower):
        part = pain.group("part") or pain.group("part2")
        return "pain", PAIN_REPLY.format(part=part), ["Build a pain-free session", "What should I do today?"]
    if _OFF_TOPIC_RE.search(lower) and not _HEALTH_RE.search(lower):
        return "off_topic", OFF_TOPIC_REPLY, ["How did I sleep?", "What should I do today?"]
    return None
