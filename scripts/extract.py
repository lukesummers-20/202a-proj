#!/usr/bin/env python3
"""Pull the module source out of an LLM response: first fenced block containing module…endmodule,
else the first module…endmodule span in the raw text. Returns (code or None, reason).
For multi_module problems the whole block (top module plus helper modules) is kept."""
import re, sys

FENCE = re.compile(r"```[ \t]*([A-Za-z0-9_+-]*)[ \t]*\n(.*?)```", re.S)
MODULE = re.compile(r"(\bmodule\s+\w+.*?\bendmodule\b)", re.S)


def extract(text, multi=False, last=False):
    """multi=True keeps every module of the first code block that has one (helper modules included).
    last=True takes the LAST fenced block that has a module instead of the first (a model that writes a
    draft and then a corrected version is scored on the corrected one; see rescore_lastblock.py)."""
    if not text:
        return None, "empty_response"
    blocks = [b for _, b in FENCE.findall(text)]
    if last:
        blocks = blocks[::-1]
    if multi:
        for b in blocks:
            if MODULE.search(b):
                first, last = b.find(MODULE.search(b).group(1)), b.rfind("endmodule") + len("endmodule")
                return b[first:last].strip() + "\n", "fenced_multi"
        m = re.search(r"\bmodule\s+\w+.*\bendmodule\b", text, re.S)
        if m:
            return m.group(0).strip() + "\n", "unfenced_multi"
    for b in blocks:
        m = MODULE.search(b)
        if m:
            return m.group(1).strip() + "\n", "fenced"
    m = MODULE.search(text)
    if m:
        return m.group(1).strip() + "\n", "unfenced"
    if blocks:
        return blocks[0].strip() + "\n", "fenced_no_module_kw"
    return None, "no_code_found"


if __name__ == "__main__":
    code, why = extract(sys.stdin.read())
    sys.stderr.write(why + "\n")
    if code:
        sys.stdout.write(code)
