"""DIA1 follow-ups are chat on the wire. Derive links per channel workspace."""

import re
from collections import defaultdict

SUFFIX = re.compile(r" \[D1:([0-9a-f]{32})\]\Z")
LINE = re.compile(
    r"(Update|Ended) ([\w-]+) @([0-9a-f]{16}|![0-9a-f]{8}-[0-9a-f]{8}) \| ([^\r\n]+)"
)


def parse(text):
    if len(text.encode()) > 165:
        return None
    match = LINE.fullmatch(SUFFIX.sub("", text))
    if match and match[4].strip():
        return (*match.groups()[:3], match[4].strip())
    return None


def reference(packet):
    if packet and re.fullmatch(r"[0-9]{1,10}/[0-9]{1,10}", packet):
        node, number = map(int, packet.split("/"))
        if max(node, number) <= 0xFFFFFFFF:
            return f"!{node:08x}-{number:08x}"


def attach(rows, aliases):
    """No stored parent. A proof or a conflicting claim can change the answer."""
    signed, claimed = defaultdict(set), defaultdict(set)
    reports = {}
    for r in rows:
        if r["kind"] in ("CHAT", "SOS") or r["damaged"]:
            continue
        rid = r["id"]
        reports[rid] = r
        packet = reference(r["packet"])
        if packet:
            claimed[packet].add(rid)
        match = SUFFIX.search(r["body"])
        if match:
            prefix = match[1][:16]
            if r["signer"]:
                signed[prefix].add(rid)
                packet = prefix
            else:
                claimed[prefix].add(rid)
        tag = re.match(r"#([\w-]+)", r["body"].strip())
        if tag and packet and r["status"] != "Declined":
            r["target"] = f"{tag[1]} @{packet}"
    for rid, packet in aliases:
        if rid in reports and (key := reference(packet)):
            claimed[key].add(rid)
    for r in reports.values():
        if "target" in r:
            key = r["target"].split("@")[1]
            if len(signed.get(key) or claimed[key]) != 1:
                del r["target"]

    seen = set()
    for r in reversed(rows):
        if r["kind"] != "CHAT" or r["damaged"] or r["delivery"] == "Canceled":
            continue
        parsed = parse(r["body"])
        if not parsed:
            continue
        word, _, key, details = parsed
        matches = signed.get(key) or claimed.get(key)
        if not matches or len(matches) != 1:
            continue
        parent = reports[next(iter(matches))]
        r["parent"] = parent["id"]
        if r["signer"]:
            uid = SUFFIX.search(r["body"])[1]
            if uid in seen:
                continue
            seen.add(uid)
        parent.setdefault("followUps", []).append(
            {"id": r["id"], "word": word, "details": details}
        )
