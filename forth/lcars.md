# LCARS: a GUI for FORTH

From the flo32. Frames of bars and elbows around one or two panes of text or graphics, in seven layouts; menus in the vertical bars; three
pop-ups; a FORTH console in a pane; a block editor, LEDIT. Keyboard and mouse alike. All of it is FORTH: `source/lcars.fb` and `source/ledit.fb`, source
blocks from 10000 and 11000 on; its words are in the vocabulary `GUI`.

    make blocks FB=source/lcars.fb FIRST=10000 PORT=COM4       on the board: 10000 RECEIVE     (once: the blocks stay on the card)
    make blocks FB=source/ledit.fb FIRST=11000 PORT=COM4                     11000 RECEIVE
    10000 LOAD                                                 loads it and starts it (once loaded: only starts it)
    LCARS                                                      starts it again

It needs the vocabulary FILE (`make system`, `forth.md`, "The directories"), which COLD loads from the card. The screen is flo32's: 640 x 480 pixels, 80 x 60
characters. It does not need FLO32 (`apps.md`).

![the seven layouts](lcars-layouts.png)

![pop-ups, the browser, the console, LEDIT](lcars-screens.png)

(Pictures of the simulated HDMI output.)

## Using it

| | keyboard | mouse |
|---|---|---|
| a menu item | F1 .. F12 (the items in order), Up / Down and Enter, or its first letter (two items with it: the letter selects the next of them, Enter runs it) | a click on it |
| back, and out at the top | ESC | a click on an elbow |
| a confirmation | Left, Right, Tab and Enter; Y, N; ESC cancels | a click on a button |
| a pop-up menu | Up, Down, Enter, a letter; ESC: none | a click on a label; elsewhere: none |

The main menu: **SYSTEM** (the processor, the memory: the dictionary, the FORTH heap
and the Lisp heap, the date and time, how long it runs, the temperature of the RTC
board's DS3231 in degrees Celsius, the card, the tasks; the time, the seconds up and
the temperature are new each second while SYSTEM is shown),
**BROWSE** (the directories), **FILES** (`DIR`), **FORTH** (the console), **LAYOUT**
(a pop-up menu of the seven), **SCAN** (graphics in a pane), **EXIT** (a
confirmation). The layouts with two menus have a second one: TIME (a status
message), CLEAR, SCAN.

BROWSE shows the current directory: its path, then `..` (the directory above; not in
the root), the directories, then the files, each with its kind and length.
Directories are PEACH, apps MINT, the other files LAVENDER. Up, Down, Page Up, Page
Down, Home, End and a letter select; Enter or a click opens: `..` goes up (Backspace
too), a directory goes in, an **app** (kind 2) is loaded: the GUI ends and the app's
first block is `LOAD`ed. An app that says `GUI-AGAIN` while it is loaded gets LCARS
back when it ends (its first line: `[DEFINED] GUI-AGAIN [IF] GUI-AGAIN [THEN]`);
after the others FORTH's prompt comes. Another file gives a status message. Its menu: OPEN, UP,
ROOT, BACK. The current directory changes with it (`DIR`, `CD` see it). In the
layouts with two panes the second one shows the selected entry: kind, format, first
block, blocks, bytes; the status the number of entries.

The console: type a line, Enter runs it (`EVALUATE`); what FORTH prints goes into the
pane, then `ok` or the error, and the stack's depth in the status. Up gives the last
line again. Its menu: CLEAR, WORDS, ORDER, STACK (`.S`), BACK. The stack is FORTH's
own: what a line leaves on it is there after the GUI too.

**A program that takes the whole screen** can be started from the console, too: an app, `EDIT`, `CLS`. What it prints goes to the screen from
then on, and when it has ended LCARS draws itself anew.

When it ends, the screen has as many columns and rows as before, and is blank; the palette and the mouse are as they were. What was on the
screen before is not kept.

## How it is drawn

- **The bars and the elbows are graphics**, their text drawn into the pixels with the kernel's `G-TYPE` in font 4, the LCARS font. A horizontal
  bar is 12 high, its free end round. Each frame (everything that hangs together)
  is one colour.
- **Black is colour 80 of the palette**, not 0: with 8 bits a pixel 0 is transparent, and the characters below would show.
- **The title and the status are inside the bars**: black text, 2 pixels above and
  below, with a black line 4 pixels before and after it. The lines are set by
  `T-LINES` (the title) and `S-LINES` (the status): 0 none, 1 before, 2 after, 3 both
  (the default). For a title without lines:
  `ALSO GUI 0 T-LINES ! PREVIOUS LCARS` A vertical
  bar is 8 x + 4 wide for labels of x characters, 2 pixels on each side, 20 at least.
  Black lines (2 pixels) cut the bars into pieces.
- **Smooth corners**: each pixel of a round edge counts which of 16 points (4 x 4)
  lie inside, and is drawn in that share of its colour. Most pixels lie wholly inside or outside, which their corners tell; only
  the others are counted. The GUI puts its 8 colours
  into the palette in 8 shades each, 16 + 8 c + s, the shades towards black
  (`$10` .. `$4F`); the entries are as at the start
  again when it ends.
- An **elbow** is a box of (bar width + 12) x 24: the outer corner round with the bar's
  width (24 at most), the inner one with 12, turned any of four ways.
- **The panes** are whole 8 x 8 blocks, text or graphics. A text pane has its own cursor
  and scrolls by itself (the screen's text window is all 60 rows; the rows of text
  under the bars are hidden by their graphics blocks). The blitter scrolls it and blanks it: for it the text memory is a
  surface of 80 x 60 pixels of 32 bits, `T-SURF`.
- **The LCARS font** is font 4 of the font RAM (`L-FONT`), which the computer starts with (`../display/video.md`):
  capitals 5 x 7 with upright strokes 2 pixels wide, like the screens' tall, narrow,
  heavy type; the small letters are small capitals (5 high), as LCARS sets them. The panes' text uses it too; LEDIT's
  block text stays in font 0 (source wants its small letters).
- **The bars and boxes** are `G-RECT`s, which the blitter fills.
- **A pop-up** is drawn into the pixels; the characters under it become graphics, and what
  was there (the pixels, the characters' layers) goes back when it closes. The text under it
  stays in the text memory all the while, and what is written there meanwhile (SYSTEM's
  clock) keeps the character's layer (`P-PUT`), so it shows only afterwards. The pixels are kept at the same place of the second screen of
  `G-MODE`, which is not shown.
- **FORTH's output into a pane**: the task's `'EMIT`
  points at `C-EMIT` while a word runs (`CAPTURE`): that is the pane's `P-EMIT`, as long as the screen is still the GUI's (`SCREEN-OK?`: a mark that nobody sees, below the graphics in the corner, is still there).

## The layouts

| `G-LAYOUT` | name | panes | menus | title | status |
|---|---|---|---|---|---|
| 0 | single | 1 | left | top bar, right | - |
| 1 | stacked | 2 (upper, lower) | left of each | upper bar, right | lower bar, right |
| 2 | open | 1 | left, upper part | top bar, right | bottom bar, right |
| 3 | mirrored | 1 | right | top bar, left | - |
| 4 | paired | 1 | left | top bar, middle | bottom bar, middle |
| 5 | side | 2 (left, right) | beside each | right top bar, right | - |
| 6 | closed | 1 | left | top bar, left | bottom bar, left half |

## A program of its own

A screen is a record: menu A, menu B (0: none), the handler of the other keys, the
init that fills the panes, the title, the status. `GUI-RUN` shows it at the top;
inside the GUI a menu item can show another with `SCREEN-RUN` (ESC comes back).

```
ALSO SYSTEM ALSO GUI
: HELLO  0 PANE  S" HELLO" HEAD  S" A PROGRAM OF ITS OWN" P-TYPE ;
: SAY  S" HI THERE" MESSAGE ;
: SURE  S" REALLY?" CONFIRM? IF BACK THEN ;
MENU M-MINE  ' SAY ITEM" SAY"  ' SURE ITEM" QUIT"  END-MENU
M-MINE 0 ' MENU-KEYS ' HELLO SCREEN S-MINE  TEXT" MINE"  TEXT" READY"
S-MINE GUI-RUN
```

| word | stack | what |
|---|---|---|
| `MENU` `ITEM"` `END-MENU` | | a menu: `MENU name  xt ITEM" LABEL" ...  END-MENU` (15 characters a label) |
| `SCREEN` `TEXT"` | ( ma mb handler init "name" -- ) | a screen, then its title and its status |
| `FIXED` | ( xt scr -- ) | the screen gets a layout of its own (xt draws it), not `G-LAYOUT`'s |
| `G-BACK` | ( -- a ) | what ESC and a click on an elbow do: `BACK`; a screen's init can put its own xt there |
| `GUI-RUN` | ( scr -- ) | the GUI with scr at the top (`LCARS` is `S-MAIN GUI-RUN`) |
| `SCREEN-RUN` | ( scr -- ) | another screen, from inside the GUI; the one before it again after |
| `BACK` | ( -- ) | leave the screen |
| `G-TICK` | ( -- a ) | an xt `EVENT` runs while it waits (SYSTEM's clock); 0 none; a new page of pane 0 ends it |
| `G-QUIT` `G-RUN` | ( -- a ) | TRUE: leave all screens at once; a block to `LOAD` after the GUI (0: none) |
| `MENU-KEYS` | ( x -- ) | the handler of a menu (Up, Down, Enter, letters) |
| `G-LAYOUT` | ( -- a ) | the layout, 0 .. 6; `REDRAW` draws the screen anew |
| `PANE` `#PANES` | ( n -- ), ( -- a ) | the pane to write in, how many the layout has |
| `P-EMIT` `P-TYPE` `P-CR` `P-.` `P-PAGE` | | as `EMIT TYPE CR . PAGE`, into the pane |
| `P-INK!` | ( c -- ) | the colour of the text from now on (0 .. 7) |
| `HEAD` | ( a n -- ) | the pane blank, a heading |
| `P-TEXT` `P-GRAPHIC` | ( -- ) | the pane's blocks text or graphics, blank |
| `P-PX0` `P-PW` `P-PH` | ( -- x y ), ( -- w ), ( -- h ) | the pane in pixels, for `P! P-LINE G-RECT ...` |
| `CAPTURE` | ( xt -- code ) | runs xt, what it prints into the pane; the error's code (0: none) |
| `MESSAGE` | ( a n -- ) | the status message: 3 seconds, or to the next key or click |
| `CONFIRM?` | ( a n -- f ) | CANCEL or CONFIRM |
| `POPUP` | ( m x y -- i ) | a pop-up menu of m's labels: the one chosen, -1 none |
| `STATUS!` | ( a n -- ) | a new status |
| `T-LINES` `S-LINES` | ( -- a ) | the black lines beside the title, the status: 0 none, 1 before, 2 after, 3 both |
| `SHADE` `FULL` | ( c level -- n ), ( c -- n ) | a colour's palette number: level 0 .. 8, full |
| `ORANGE LAVENDER PINK MINT PEACH BLUE RED YELLOW` | ( -- c ) | the colours, 0 .. 7 |

The shadow blocks (10001, 10003, ...) say what each word does: F10 in the editor. `GUI` has words with the kernel's names: `SCREEN`, `EVENT`, `AREA`,
`SHADE`, `FLIP`. So a program that needs the kernel's compiles them before `ALSO GUI`.

## LEDIT: the block editor

EDIT ([editor.md](editor.md)) in an LCARS frame. One block on the whole
screen (the 72 x 56 characters all shown), the same keys and the same words underneath
(the vocabulary EDITOR); only the screen and
the questions for a number are its own.

    11000 LOAD        loads it (LCARS too, not started, when it is not loaded) and edits block SCR (1024 below 1024); once loaded it only edits
    1030 LEDIT        edits block 1030; 1031 LEDIT the same, with the shadow block shown

As in EDIT the source block and its shadow block are both there, each with its changes: F10 shows the other one, F2 writes both.

The text is as far right as it goes (x 64 .. 639). The top bar: the block and its
title; it turns red while there are changes not written, in the block shown or in the other one. The bottom bar: INSERT /
OVERWRITE, the line and the column, NEXT and the block `LOAD` goes on with, the type
(BLOCK, PART, APP, DOC), the language (FORTH or SCHEME: the block's format), CHANGED. The menu in the left bar
(lavender, the frame orange): a button for each key, the key on the first line, what
it does on the second (cut to 5 characters: RESTO, SHADO); a click on one is that key.
A click on the text or the title puts the cursor there.

| key | |
|---|---|
| F1 | title / text (Up from the first line goes to the title too) |
| F2 F3 | write the block, restore it from the card |
| F4 | the next block (LOAD goes on with it): a pop-up asks for the number |
| F5 F6 | insert, delete a line |
| F7 | the block's type: block, part, app, doc |
| F8 | the details: version, shadow block, type, language, when it was written (EDIT: both blocks side by side) |
| F9 | the block's language: FORTH or Scheme (its format; `scheme.md`) |
| F10 | go to the shadow block and back |
| F11 | the shadow block (asked in a pop-up) |
| F12, ESC, an elbow | exit; with changes not written a confirmation first |
| Page Up / Page Down | the block 2 before / after (not with changes) |
| Insert | insert / overwrite |

Started from the FORTH prompt, LEDIT is the GUI's only screen; typed into LCARS's console, it opens over LCARS and ESC
goes back to the console. Its words are in the vocabulary `LEDITOR`, `LEDIT` in FORTH.

## Against flo32

- `GUI-CODE` and `GUI-XT` are not in the kernel: `GUI-ON` ( -- a ) in GUI is true while it runs, and `LCARS` starts it.
- An app may run from the console (above); on the flo32 Chess had to refuse.
- SYSTEM shows the Lisp heap's size, but not what Scheme uses of it. The temperature is asked anew each second, so it shows also for a clock module that is plugged in later.
- A click counts where the pointer was when the button went down.

## Not yet

- words wrapped at their ends in a pane (now a line goes on at any character)
- the mouse's wheel, dragging, a scroll bar
- the status in the layouts single, mirrored and side (they have no place for it)
- fonts of other sizes in the bars

## Testing

    make apps APPS=lcars        seven short sessions on the simulated computer (app_lcars.txt), pictures in build/
    make apps APPS=ledit        two with the editor

With the USB keyboard and the mouse: every layout; the menu by function key, letter and click; the three pop-ups; SYSTEM; BROWSE into a directory, out of
it, and an app started from it; in the console a line, an error, `CLS`, `EDIT`, `LEDIT` and Invaders; in LEDIT the text, the title, NEXT, the shadow block, INFO,
restore, and leaving with changes; out by EXIT, Esc and an elbow, with the stack, the search order and the columns as before. The answers are compared, the pictures were
looked at. Not tested: a real monitor, keyboard, mouse and card.
