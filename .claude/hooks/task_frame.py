#!/usr/bin/env python3
"""UserPromptSubmit hook: inject the task frame on every user message.

No keyword detection: whether a message is a defect report, a new request or a question,
the same frame applies. The failure it targets is treating the latest message as the
whole task and "the user stopped reporting it" as done.
"""
import json
import sys

FRAME = """TASK FRAME (injected on every message; apply it, don't recite it)
1. Goal: the user's standing goal for this work is the task, not this message. This message
   is new evidence against that goal. A reported problem is a symptom of a gap in your model;
   find the gap, not just the symptom.
2. Done = every requirement the user has stated for this work holds. Rebuild that list from
   the conversation before acting. "The user stops reporting it" is not done.
3. State: list every place the relevant state lives (source, git history, build products,
   running processes, installed apps and devices, config, docs, memory) and check each.
4. Your prior outputs (code, comments, docs, memory, earlier claims) are hypotheses. Re-verify
   any you build on, and say which ones this message invalidates.
5. Second attempt at the same issue: stop tuning. Name the problem class and its standard
   solution, and explain why the previous attempts failed, before editing.
6. Verify by running against each requirement. Report plainly what was not verified."""


def main():
    try:
        json.load(sys.stdin)
    except Exception:
        pass
    print(json.dumps({"hookSpecificOutput": {
        "hookEventName": "UserPromptSubmit",
        "additionalContext": FRAME,
    }}))


if __name__ == "__main__":
    main()
