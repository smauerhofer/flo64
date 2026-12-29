# The apps

Fourteen programs from the flo32 and an editor, as source blocks in `source/`, and the vocabulary they share. Each goes onto the card once and starts
with one LOAD:

    make blocks FB=source/invaders.fb FIRST=1100 PORT=COM4
    on the board:   1100 RECEIVE      (once: the blocks stay on the card)
                    1100 LOAD         (loads it and starts it)

**First [flo32.fb](source/flo32.fb), at block 1080**: flo32's screen. All of them but the PWM module, Scheme, LCARS and LEDIT LOAD it by themselves, from that place.

| block | file | what | its word |
|---|---|---|---|
| 1024 | `demo.fb` | the graphics and the text in nine pictures | `DEMO` |
| 1080 | `flo32.fb` | the vocabulary FLO32 (below) | |
| 1100 | `invaders.fb` | Space Invaders | `INVADERS` |
| 1200 | `climb.fb` | Barrel Climb | `CLIMB` |
| 1300 | `chess.fb` | Chess: the board, the clocks, the list of moves; no rules yet | `CHESS` |
| 1400 | `firefly.fb` | Firefly, a maze | `FIREFLY` |
| 1500 | `lander.fb` | Lunar Lander | `LANDER` |
| 1600 | `brickfall.fb` | Brickfall | `BRICKFALL` |
| 1700 | `defense.fb` | City Defense, with the mouse | `DEFENSE` |
| 1800 | `swarm.fb` | Star Swarm | `SWARM` |
| 1900 | `pwm.fb` | a PCA9685 module on I2C: 16 PWM outputs, servos | `.PCA`, `SERVO`, `DUTY!` .. |
| 5000 | `scheme.fb` | Scheme ([scheme.md](scheme.md)) | `SCHEME` |
| 10000 | `lcars.fb` | LCARS, a GUI with menus, a browser and a console ([lcars.md](lcars.md)) | `LCARS` |
| 11000 | `ledit.fb` | the block editor in an LCARS frame; loads LCARS | `LEDIT` |
| 20000 | `entris.fb` | a slideshow: Entris Banking | `ENTRIS` |
| 21000 | `grenchen.fb` | a slideshow: the city of Grenchen, with photos | `GRENCHEN` |

- **Esc** ends each of them, and the text screen is back as it was, also after an error. The word starts it again.
- **The keys** are in the shadow block of the app's first block: `1101 LIST`. The games read which keys are held down, so they need the USB
  keyboard; a terminal's characters are not enough. P is a pause and M the sound in all games.
- **A second LOAD** loads nothing again: it starts the app, and for the PWM module does nothing.
- An app's words are in a vocabulary of its own, whose name is in its first block; only its start word is in FORTH.

## All of it at once: make card

    make card PORT=COM4

fills a new card: the kernel, flo32's fonts 0 to 4 (range FONTS), the directories (`source/file.fb`), and every file of the table above at its block, with
the slideshows' letters and photos. **All that was on the card is lost;** it asks before it begins. The PC types the FORTH words itself, over the serial port
(`card.py`); about 7 minutes. No terminal may be open meanwhile.

1. The bitstream `../computer/build/flo64.fs` goes into the FPGA, until the power is off. It is not built here: if there is none, it says so.
2. The boot loader asks for a kernel and gets it. If one starts from the card or the flash, that one installs the new one, and the computer starts again.
3. `S" flo64" NEW-VOLUME`, `INSTALL`, and a `RECEIVE` for each file.
4. The computer starts again, and FORTH must come from the card without a complaint.

| | |
|---|---|
| `KEEP=1` | brings an older card up to date: no `NEW-VOLUME`, all other blocks stay |
| `PRESS=1` | no bitstream (the board has one in its flash, say): press S1 when asked, twice or three times |
| `BURN=1` | the bitstream into the flash, too |
| `SLIDES=0` | without the slideshows' letters and photos: about 5 minutes |
| `VOLUME=name` | the card's name |
| `YES=1` | does not ask |

It stops at the first error, and says where and what the board answered; then simply once more. An app that the card starts by itself is ended with Esc, and
its startup block removed. Invaders and Barrel Climb look only at the USB keyboard: press Esc there, or hold S2 while the computer starts.

**Tested:** `make cardcheck` (10 s): a board written in Python, with a new card, older kernels, startup blocks, and 14 faults at which it must stop, each at the right place.
`make cardcheck-sim` (16 minutes): the same `card.py` talks with the real loader and the real kernel in the simulated computer: an empty card, the kernel, the volume, INSTALL,
three files (one at block 11000), the start from the card, and an app from it. Not tested: a real serial port, openFPGALoader, a real card.

## The slideshows' fonts and pictures

Their letters are smooth: the PC renders them from its own fonts, Grenchen's photos too. Both need Python with Pillow.

    make slides                                        build/entris.fnt, grenchen.fnt, grenchen.pic
    make file FILE=build/entris.fnt PORT=COM4          on the board: 20100 RECEIVE
    make file FILE=build/grenchen.fnt PORT=COM4        on the board: 21100 RECEIVE
    make file FILE=build/grenchen.pic PORT=COM4        on the board: 21200 RECEIVE   (247 blocks)

`make slides` takes the photos from `build/grenchen/`, and fetches those that are not there from grenchen.ch. A slideshow whose font got a new
character needs `make slides` again.

## FLO32: flo32's screen

640 x 480 pixels of 8 bits, 80 x 60 characters of 8 x 8, 32 sprites with 32 patterns of 16 x 16. `1080 LOAD`, then `ALSO FLO32`. An app is
written like this:

    [DEFINED] GAME [IF] GAME \\S [THEN]        // in a .fb file; in the editor \S
    VOCABULARY GAMING
    [UNDEFINED] FLO32 [IF] 1080 LOAD [THEN]
    ALSO FLO32 ALSO GAMING DEFINITIONS
    ...
    FORTH-WORDLIST SET-CURRENT
    : GAME  SCREEN32 ['] (GAME) CATCH  END-GAME  SCREEN-BACK  THROW ;
    ONLY FORTH DEFINITIONS
    GAME

| words | |
|---|---|
| `SCREEN32` `SCREEN-BACK` | the app begins and ends: `60-ROWS` with `8 G-MODE`, and what was there before |
| `T-XY T-COL T-ROW` `G-XY G-COL G-ROW` `TEXT` | which characters show text and which the graphics |
| `TEXT-CELL ( col row -- a )` | the character's 32 bits |
| `FRAME-WAIT` | the next picture |
| `P-HLINE P-VLINE P-RECT` `BLIT BFILL` | lines, an outline; the blitter with addresses in `PIXEL-RAM` |
| `PAL! START-COLOUR PAL-START` | the palette with colours as `$BBGGRR` |
| `FONT0 FONT!` | font 0 with 8 bytes a character; 2 KB as a font |
| `PATTERN! PATTERN-FILL PATTERN-PIXEL!` `SPRITE SPRITE-LOOK! ..` | the sprites by the number of their pattern |
| `KEYS-HELD` `BUTTON?` `MOUSE-POINTER` | the keys that are down, the board's buttons, the pointer |

The shadow blocks 1081, 1083 and 1085 describe them all. What differs from the flo32:

- **The blitter works beside the program.** After G-RECT, G-COPY, P-LINE, BLIT or BFILL the pixels are not all there yet: `BLIT-WAIT` before
  `C@`, `C!` or `MOVE` in `PIXEL-RAM`. `P@` and `P!` wait by themselves.
- **G-XY puts a space in the character's place**; the flo32 kept the character unseen.
- **Cells have 64 bits**: a table of `,` takes 8 bytes an entry; the palette, the text cells and the registers are read with `W@`.

## Testing

    make apps                          the games, the PWM module and Scheme in simulation
    make apps APPS=shows               the demo and the two slideshows
    make apps APPS=lcars               LCARS; APPS=ledit its editor
    make apps APPS="invaders chess"    some of them; grenchen2 is the second part of a slideshow

Each takes 20 to 30 minutes, SIDE=8 programs side by side.

`apptest.py` loads each app on the simulated computer, plays it with keys held down (the game's own steps, without waiting for the pictures),
ends it, and loads it a second time. It checks what FORTH answers, that the stack is empty and that no word is unknown. The pictures are
in `build/app_NAME_n.png`, to look at; the random numbers make them a little different when the program's speed changes.

Tested so (2026-12-28), with the complete kernel: all of them, 0 wrong (LCARS and LEDIT: `lcars.md`, "Testing"). In the slideshows a wait takes no time then, and two
things have fewer steps: the figures that count up and the riders of the velodrome. Not tested: a real monitor, keyboard, mouse and card, and how the sounds sound.
