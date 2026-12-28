# The mouse

`mouse.fs`, part of the kernel: COLD compiles it. Tried in simulation only. The hardware is described in `../keyboard/keyboard.md`.

    MOUSE-ON                                    an arrow in the middle of the screen, it follows the mouse
    MOUSE@ . . .                                buttons, y, x
    : CLICKS ( -- )  MOUSE-ON BEGIN 0 MOUSE-CLICK? IF CLICK-CELL SWAP . . CR THEN PAUSE KEY? UNTIL KEY DROP MOUSE-OFF ;
    MOUSE-OFF

After COLD the mouse is off. `MOUSE-ON` may be used without a mouse; the arrow stands still then. The block editor uses the mouse by itself (`editor.md`).

| word | what |
|---|---|
| `MOUSE-ON` ( -- ) | follows the mouse, with an arrow that begins in the middle; what was done before is forgotten |
| `MOUSE-OFF` ( -- ) | no longer, and the pointer is gone |
| `MOUSE-HIDE` `MOUSE-SHOW` ( -- ) | the pointer away and back; the mouse is followed all the time |
| `MOUSE@` ( -- x y buttons ) | where it points to, and which buttons are down: 1 left, 2 right, 4 middle, added |
| `MOUSE-CELL` ( -- col row ) | the character it points to |
| `MOUSE-BUTTON?` ( n -- f ) | is button n down now? 0 left, 1 right, 2 middle |
| `MOUSE-CLICK?` ( n -- f ) | did button n go down since this was asked the last time? No click is missed, however late a program asks |
| `CLICK-XY` ( -- x y ), `CLICK-CELL` ( -- col row ) | where it was when a button went down the last time; the pointer may have moved on since |
| `MOUSE-XY!` ( x y -- ) | puts it there |
| `MOUSE-X` `MOUSE-Y` `MOUSE-BUTTONS` `MOUSE-WHEEL` ( -- a ) | the variables. `MOUSE-WHEEL` adds up the wheel's steps, away from the hand is positive |
| `MOUSE-POINTER` ( s x y -- ) | another pointer: surface s (`graphics.md`, "Sprites"), its pixel x y is the tip |

x and y are pixels as in `graphics.md`: 1280 x 720 with 160 columns, 640 x 360 with 80, 640 x 480 with `60-ROWS`. The pointer stays inside; after a change of the columns it comes
back inside with the next movement.

**The pointer is sprite 0**, in front of everything. A program with a mouse uses the sprites from 1 on. `SPRITES-OFF` takes the pointer away, too;
`MOUSE-SHOW` brings it back. While `SPRITES-HOLD` is on, it stands still.

## Against flo32

- `MOUSE-POINTER` takes a surface, not a pattern's number; `MOUSE-ARROW` is gone.
- `CLICK-XY` and `CLICK-CELL` are new.
- The keyboard's interrupt follows the mouse, not that of the picture.

## How it is made

- The keyboard's interrupt (8; `irq_kbd` in `forth.s`) reads the mouse's register, adds up the movements, keeps them inside the picture, counts the clicks and
  writes sprite 0's place. The video unit takes that over for the next picture. So the pointer moves also while a program never pauses.
- Its state is at `MOUSE-VARS`, 12 cells among the kernel's globals. The arrow is a surface of 32 bits at `3C0E_0000`; so it does not depend on the palette,
  and `V-EMPTY` does not free it.

Tested: 26 tests (`mousetest.fs`), then reports of a mouse on the simulated wire, at the prompt and in the editor (`mousetyped.txt`). Eight mistakes put in on purpose: five
were found at once, the other three after sharper tests had been added (the lower edge, a pointer whose tip is not its corner, the sprites after the editor).
Not tested: a real mouse; whether its speed is pleasant; the arrow on a real screen (its pixels and its place are checked, not a picture).
