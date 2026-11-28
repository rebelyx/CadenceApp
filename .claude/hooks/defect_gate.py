#!/usr/bin/env python3
"""UserPromptSubmit hook: when the user reports a defect or rejects a result, inject a
root-cause protocol into context. From the 2nd defect report in a session on, escalate:
the current approach is presumed wrong and must not be tuned further.

Origin: the Reels gesture saga (2026-09-28). Three user defect reports in 35 minutes, three
patches in the same SwiftUI layer, each announced as fixed after checking only the newest
symptom. A fresh session told to "research the industry standard" fixed it in ~5 minutes.
This hook makes that intervention automatic at the moment it is needed.
"""
import json
import os
import re
import sys

DEFECT = re.compile(
    r"还是有问题|还是不行|仍然|依然|不生效|没生效|没修好|没有修好|不对|错了|有问题|恶性|"
    r"crash|崩溃|闪退|卡死|frozen|卡顿|bug|broken|doesn'?t work|not working|still (?:broken|fails|wrong)|"
    r"regression|回归|胡几把|胡扯|瞎搞|失效|无法触发|完全不|错乱|很糙|非常糙",
    re.IGNORECASE,
)

FIRST = """[defect-gate] The user just reported a defect or rejected a result. Before editing any file:
1. Rebuild the COMPLETE requirement set for this feature from every user statement in this conversation, not only this message. The fix must satisfy all of them; list them.
2. Name the problem CLASS (example: "two recognizers competing for one touch" is an arbitration problem) and the standard Apple/industry solution for that class.
3. List which of your prior outputs (code, comments, docs, memory) this report invalidates. Do not build on them.
4. Say how you will verify against EVERY requirement in step 1, by running it. "No crash" or "tests pass" is not verification of behavior.
Separate what you observed from what you infer."""

ESCALATE = """[defect-gate] STOP. This is defect report #{n} in a row. Your current approach is presumed wrong.
Do not tune parameters, add guards, or add workarounds to it.
Before any edit, write for the user:
1. Why each previous attempt failed: the mechanism, not the symptom.
2. The standard solution for this problem class (Apple docs / established practice), and whether your approach is that solution. If not, switch to it, or justify staying in one sentence.
3. The full requirement list, and how each item will be verified by running it.
Only then edit."""


def main():
    data = json.load(sys.stdin)
    prompt = re.sub(r"【.*?】", "", data.get("prompt") or "", flags=re.DOTALL)
    state_dir = os.path.join(os.path.dirname(os.path.abspath(__file__)), ".state")
    os.makedirs(state_dir, exist_ok=True)
    path = os.path.join(state_dir, f"defects-{data.get('session_id', 'unknown')}.json")
    if not DEFECT.search(prompt):
        if os.path.exists(path):
            os.remove(path)
        return
    try:
        n = json.load(open(path)).get("streak", 0) + 1
    except (OSError, ValueError):
        n = 1
    json.dump({"streak": n}, open(path, "w"))
    text = FIRST if n == 1 else ESCALATE.format(n=n)
    print(json.dumps({"hookSpecificOutput": {"hookEventName": "UserPromptSubmit", "additionalContext": text}}))


if __name__ == "__main__":
    main()
