# The block editor

`editor.fs`, after flo32's; part of the kernel, so it is there after every start.

| word | what |
|---|---|
| `u EDIT` | edits source block u and its shadow block on the whole screen, then gives the screen back as it was |
| `u LIST+` | prints a source block and its shadow block side by side; u is one of the two |
| `EKEY` ( -- x ) | the next key: a character, or a key without one: `K-UP K-DOWN K-RIGHT K-LEFT K-HOME K-END K-INSERT K-DELETE K-PRIOR K-NEXT K-F1` (Fn is `K-F1 n + 1-`) |

The keys come from the USB keyboard or from a terminal at the serial port; the editor draws on the screen only. The USB mouse
works beside them.

## Two blocks at once

EDIT always holds two blocks: the source block and its shadow block. It works on copies: nothing goes onto the card before F2.

- The shadow block is the one that the source block's header says. If it says 0, an even block u has u + 1.
- `EDIT` of a shadow block shows its source block, too: that is u - 1, if u is odd and has no shadow block itself.
- There are two views, F8 changes between them:
  - **one block alone**, in two halves: lines 0 .. 27 on the left, 28 .. 55 on the right;
  - **both blocks**, the source on the left, the shadow on the right, line beside line. 41 of the 56 lines show; both sides scroll together,
    and the cursor's line is marked on both.
- F10 moves the cursor to the other block, in both views; its line and column stay.
- F5 and F6 change only the block with the cursor. The other one's lines do not move with it.

## The screen

![The editor with both blocks, from the simulation](editor.png)

    row 0       the block, its title, the block that LOAD goes on with; CHANGED: not written yet, NEW: it was no source block,
                DAMAGED: its CRC is wrong
    row 1       a ruler, the cursor's column marked
    rows 2-42   the text, with the lines' numbers
    row 43      insert or overwrite, line:column, the version, the kind, the language, the shadow (or source) block, when it was written;
                on the right a message, until the next key
    row 44      the function keys

## The keys

| key | what |
|---|---|
| F1 | the title or the text (also Up on line 0; Down or Enter in the title) |
| F2 | writes the block, and the other one if it is changed: version + 1, a new time and CRC |
| F3 | the block with the cursor again as it is on the card |
| F4 | the block that LOAD goes on with: type its number, Enter. The first digit replaces the old number, Esc: no change, 0: none |
| F5, F6 | puts in a blank line (the last line must be blank), takes the cursor's line out |
| F7 | the kind: block, part, app, doc |
| F8 | one block or both |
| F9 | the language: FORTH or Scheme |
| F10 | the cursor to the other block |
| F11 | the source block's shadow block: its number, as with F4 (first write or restore a changed shadow block) |
| F12 | the end; if something is not written, only when pressed twice |
| Page Up, Page Down | the source block 2 before, 2 after, with its shadow block (first F2 or F3) |
| Insert | insert or overwrite |
| arrows, Home, End | End: behind the line's last character |
| Backspace, Delete | the character on the left, at the cursor |
| Enter, Tab | the start of the next line, the next column that is a multiple of 8 |

## The mouse

| | what |
|---|---|
| a click into the text or a title | the cursor goes there, also into the other block |
| a click on the last row | the key that is written there: F1 to F12, PgUp, PgDn |
| the wheel | the cursor 3 lines up or down |

Only the left button counts. While a number is asked for (F4, F11) clicks do nothing. The editor always shows the arrow; at its end the pointer, sprite 0 and
the mouse are as before.

**A block marked NEW may hold something else than source**, a font or a file: F2 makes a source block of it, and what was in it is lost. The volume (block 0)
and directory blocks cannot be edited.

## How it is made

- The editor's words are in the vocabulary `EDITOR`: `ALSO EDITOR WORDS` shows them. What a key does is in three tables, `ED-KEYS`, `ED-TEXT-KEYS` and
  `ED-TITLE-KEYS`: a key and an xt.
- `ED-S` is the side, 0 the source and 1 the shadow, that most words mean; `ED-OTHER` executes a word for the other one.
- The characters go straight into the text memory, by a word in machine code. After a key only the rows that can have changed are drawn, about 1 ms at
  50 MHz; the whole screen takes about 5 ms.
