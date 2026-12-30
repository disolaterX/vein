#!/usr/bin/env python3
"""Copies dictation text and the dictionary from VoiceInk into Vein. VoiceInk's files are only read."""
import json
import os
import sqlite3
import sys
import urllib.parse

SRC = os.path.expanduser("~/Library/Application Support/com.prakashjoshipax.VoiceInk")
OUT = os.path.expanduser("~/Library/Application Support/Vein")
APPLE_EPOCH = 978307200


def rows(name, sql):
    db = sqlite3.connect(f"file:{urllib.parse.quote(SRC)}/{name}?mode=ro", uri=True)
    try:
        return db.execute(sql).fetchall()
    finally:
        db.close()


os.umask(0o077)
os.makedirs(OUT, exist_ok=True)
history, dictionary = os.path.join(OUT, "history.jsonl"), os.path.join(OUT, "dictionary.txt")
if os.path.exists(history) or os.path.exists(dictionary):
    sys.exit("Vein already has data; nothing was changed.")

entries = rows("default.store", """
    select ZTIMESTAMP, ZDURATION, coalesce(nullif(trim(ZENHANCEDTEXT), ''), ZTEXT) from ZTRANSCRIPTION
    where ZTRANSCRIPTIONSTATUS = 'completed' and trim(coalesce(ZTEXT, '')) != '' order by ZTIMESTAMP""")
with open(history, "x", encoding="utf-8") as f:
    for at, secs, text in entries:
        f.write(json.dumps({"at": int(at + APPLE_EPOCH), "secs": round(float(secs or 0), 2), "text": text}, ensure_ascii=False) + "\n")

words = [w for (w,) in rows("dictionary.store", "select ZWORD from ZVOCABULARYWORD where ZWORD != '' order by ZDATEADDED")]
rules = rows("dictionary.store", "select ZORIGINALTEXT, ZREPLACEMENTTEXT from ZWORDREPLACEMENT where ZISENABLED = 1 order by ZDATEADDED")
with open(dictionary, "x", encoding="utf-8") as f:
    f.write("# One per line. A word on its own helps Vein hear it. Use: heard => written\n")
    f.writelines(w + "\n" for w in words)
    for heard, written in rules:
        f.writelines(f"{h.strip()} => {written}\n" for h in heard.split(",") if h.strip())
print(f"{len(entries)} dictations, {len(words)} words, {len(rules)} replacements")
