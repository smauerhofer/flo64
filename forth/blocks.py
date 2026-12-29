#!/usr/bin/env python3
"""blocks.py: FORTH source written on the PC as source blocks, to send to the board (from flo32, whose blocks they are).

  python blocks.py [--first 1024] demo.fb [-o build/demo.blk]

The input is a text file of blocks. A line "@block" starts a source block, "@shadow"
its shadow block (the documentation of it); the lines after it are the block's text
(56 lines of 72 characters at most, tabs every 8 columns):

    @block title="graphics demo" type=app
    [DEFINED] BOX [IF] \\\\S [THEN]        // loaded already: nothing
    : BOX ( x y w h c -- ) ... ;
    @shadow
    BOX draws a box: x y its corner, w h its size, c its colour
    @block title="graphics demo 2" type=part
    ...

**An app is not loaded twice**: the first line of a block of type app (but for comments) must be
    [DEFINED] NAME [IF] \\\\S [THEN]     or     [DEFINED] NAME [IF] NAME \\\\S [THEN]     (its arguments may stand in front of the second NAME)
and of an app in Scheme     (if (not (defined? 'NAME)) (load N))     N: the block with its code
else the file is refused (forth.md, "The card and the blocks").

Lines before the first @block are a comment and left out. Options of @block:

    title="..."   the title, 32 characters at most (default: none)
    type=X        0 or block (ordinary, the default), 1 or part (a part of a larger
                  program), 2 or app (a whole application: APPS finds it), 4 or doc
                  (documentation; every shadow block is one)
    next=N        the block LOAD goes on with: auto (the default) the next @block of
                  the file, 0 none (the last @block: always 0 unless given), or a number
    lang=L        the language of the text, the format byte (57): forth (0) or scheme
                  (1: LOAD refuses it, Scheme's (load u) reads it). The default: scheme
                  for a .scm file, else forth

and of @shadow: title="..." (default: the source block's title).

The blocks go in pairs, as the editor keeps them: the source block on an even number,
its shadow block right after it (u + 1), an empty shadow block when there is no
@shadow. So --first (default 1024) must be even, and the board must take the file at
the same block: the output is sent with

    make blocks FB=demo.fb FIRST=1024 PORT=COM4      then type:  1024 RECEIVE

The output is the blocks as they are on the card, 4096 bytes each: the header (the
magic $900DF00D, the title, next, shadow, the type, the language; the version, CRC and last
modified are 0: writing the block on the board fills them in), then the text.
"""
import argparse
import re
import shlex
import struct
import sys

MAGIC = 0x900DF00D
COLS, ROWS, HEAD = 72, 56, 64
TYPES = {"0": 0, "block": 0, "1": 1, "part": 1, "2": 2, "app": 2, "application": 2,
         "4": 4, "doc": 4}
LANGS = {"forth": 0, "0": 0, "scheme": 1, "scm": 1, "1": 1}


class Error(Exception):
    pass


def parse(path):
    """The @block / @shadow sections of the file: a list of
    {"opts": {...}, "lines": [...], "shadow": None or {"opts":..., "lines":...}}."""
    blocks, cur = [], None
    try:
        f = open(path, encoding="utf-8")
    except OSError as e:
        raise Error(f"{path}: {e.strerror}")
    with f:
        for no, raw in enumerate(f, 1):
            line = raw.rstrip("\r\n")
            word = line.split(None, 1)[0] if line.strip() else ""
            if word in ("@block", "@shadow"):
                try:
                    opts = dict(o.split("=", 1) for o in shlex.split(line[len(word):]))
                except ValueError:
                    raise Error(f"{path}({no}): options are name=value: {line}")
                sec = {"opts": opts, "lines": [], "at": no}
                if word == "@block":
                    cur = sec
                    cur["shadow"] = None
                    blocks.append(cur)
                elif cur is None:
                    raise Error(f"{path}({no}): @shadow before the first @block")
                elif cur["shadow"] is not None:
                    raise Error(f"{path}({no}): a second @shadow for one @block")
                else:
                    cur["shadow"] = sec
                continue
            if cur is None:
                continue                            # before the first @block: a comment
            target = cur["shadow"] if cur["shadow"] is not None else cur
            target["lines"].append((no, line.expandtabs(8).rstrip()))
    if not blocks:
        raise Error(f"{path}: no @block in it")
    return blocks


def text_bytes(path, sec, source=True):
    """The 56 lines of a section as 4032 bytes (Latin-1, the screen's font 0). In a
    block LOAD interprets (source) a line of all 72 characters runs into the next one
    (a block has no line ends): a word at its end and one at the next line's start
    would be one word, so that is an error."""
    lines = sec["lines"]
    while lines and not lines[-1][1]:
        lines = lines[:-1]                          # blank lines at the end don't count
    if len(lines) > ROWS:
        raise Error(f"{path}({sec['at']}): {len(lines)} lines, a block holds {ROWS}")
    out = bytearray(b" " * (COLS * ROWS))
    for k, (no, line) in enumerate(lines):
        if len(line) > COLS:
            raise Error(f"{path}({no}): {len(line)} characters, a line holds {COLS}")
        try:
            b = line.encode("latin-1")
        except UnicodeEncodeError:
            raise Error(f"{path}({no}): a character that is not Latin-1")
        out[k * COLS:k * COLS + len(b)] = b
        if source and len(line) == COLS and k + 1 < len(lines) and line[-1] != " " \
                and lines[k + 1][1][:1] not in ("", " "):
            raise Error(f"{path}({no}): 72 characters, and the next line goes on at its "
                        f"start: LOAD would read the two as one word (make it 71)")
    return bytes(out)


def title_bytes(path, sec, title):
    try:
        t = title.encode("latin-1")
    except UnicodeEncodeError:
        raise Error(f"{path}({sec['at']}): the title has a character that is not Latin-1")
    if len(t) > 32:
        raise Error(f"{path}({sec['at']}): the title has {len(t)} characters, 32 at most")
    return t.ljust(32, b" ")


def block(title, nxt, shadow, typ, text, fmt=0):
    head = struct.pack("<I32sIIIIIBB", MAGIC, title, nxt, shadow, 0, 0, 0, typ, fmt)
    return head.ljust(HEAD, b"\0") + text


GUARD = re.compile(r"\[DEFINED\]\s+(\S+)\s+\[IF\]\s+(?:(?:[^\s\[]+\s+)*?\1\s+)?\\\\S\s+\[THEN\](\s|$)", re.I)
SCM_GUARD = re.compile(r"\(if\s+\(not\s+\(defined\?\s+'\S+\)\)\s+\(load\s+\d+\)\)", re.I)


def guarded(path, b):
    """an app begins with the line that ends its LOAD when it is there already; one of Scheme loads its other blocks only once"""
    scheme = b["opts"].get("lang", "scheme" if path.lower().endswith(".scm") else "forth") in ("scheme", "1")
    for _, line in b["lines"]:
        text = line.strip()
        if text and not text.startswith(";" if scheme else "//"):
            if (SCM_GUARD if scheme else GUARD).match(text):
                return
            break
    raise Error(f"{path}({b['at']}): an app must begin with a guard against loading it twice: "
                + ("(if (not (defined? 'NAME)) (load N))" if scheme else "[DEFINED] NAME [IF] NAME \\\\S [THEN], or without the second NAME"))


def build(path, first):
    if first % 2:
        raise Error(f"--first {first}: source blocks are even (their shadow blocks odd)")
    blocks = parse(path)
    deflang = "scheme" if path.lower().endswith(".scm") else "forth"
    out = []
    for k, b in enumerate(blocks):
        u = first + 2 * k
        o = b["opts"]
        unknown = set(o) - {"title", "type", "next", "lang"}
        if unknown:
            raise Error(f"{path}({b['at']}): unknown options {sorted(unknown)}")
        typ = o.get("type", "0").lower()
        if typ not in TYPES:
            raise Error(f"{path}({b['at']}): type={typ}: 0/block, 1/part, 2/app or 4/doc")
        if TYPES[typ] == 2:
            guarded(path, b)
        nxt = o.get("next", "auto").lower()
        if nxt == "auto":
            nxt = u + 2 if k + 1 < len(blocks) else 0
        else:
            try:
                nxt = int(nxt, 0)
            except ValueError:
                raise Error(f"{path}({b['at']}): next={nxt}: auto, 0 or a block number")
        lang = o.get("lang", deflang).lower()
        if lang not in LANGS:
            raise Error(f"{path}({b['at']}): lang={lang}: forth or scheme")
        title = o.get("title", "")
        out.append(block(title_bytes(path, b, title), nxt, u + 1, TYPES[typ],
                         text_bytes(path, b), LANGS[lang]))
        s = b["shadow"]
        if s is not None:
            unknown = set(s["opts"]) - {"title"}
            if unknown:
                raise Error(f"{path}({s['at']}): unknown options {sorted(unknown)}")
            stitle, stext = s["opts"].get("title", title), text_bytes(path, s, False)
        else:
            stitle, stext = title, b" " * (COLS * ROWS)
        # a shadow block: shadow 0 (the editor's F10 goes back to u), type 4 (doc), no next
        out.append(block(title_bytes(path, s or b, stitle), 0, 0, 4, stext))
    return blocks, b"".join(out)


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("input", help="the text file of blocks (.fb)")
    ap.add_argument("-o", "--output", help="the blocks (default: the input's name .blk)")
    ap.add_argument("--first", type=int, default=1024,
                    help="the block the board takes it at (even; default 1024)")
    a = ap.parse_args()
    out = a.output or (a.input.rsplit(".", 1)[0] + ".blk")
    try:
        blocks, data = build(a.input, a.first)
    except Error as e:
        sys.exit(f"blocks: {e}")
    open(out, "wb").write(data)
    n = len(data) // 4096
    print(f"blocks: {out}: {len(blocks)} source blocks with their shadow blocks, "
          f"{n} blocks: {a.first} .. {a.first + n - 1}")
    print(f"        on the board: {a.first} RECEIVE")


if __name__ == "__main__":
    main()
