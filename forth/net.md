# The network

`net.fs` and `inet.fs`, parts of the kernel: COLD compiles them. Ethernet with ARP, IPv4, ping, UDP and DHCP; names (DNS), the time (NTP), files from the PC (TFTP) and TCP.
Tried in simulation only. The module and its wires: `../net/net.md`.

    NET-ON   DHCP .   .NET                      on; an address from the router (-1: got one); what it is
    192 168 1 1 IP PING                         does it answer, and how fast?

    5000 UDP-OPEN CONSTANT S                    port 5000 of ours
    S" hello" 192 168 1 20 IP 6000 S UDP-SEND . to port 6000 of 192.168.1.20
    PAD 80 1000 S UDP-RECEIVE                   the next one, for a second at most

After COLD the network is off. While it is on, the task `NETWORK` takes the frames that come, and answers to ARP and ping by itself, also while a program
runs that does `PAUSE`, `MS` or `KEY` now and then.

| word | what |
|---|---|
| `NET-ON` ( -- ) | waits for the cable, 5 seconds at most; an error message if there is no module or no link. Say it again after the cable was at another device: it takes over the speed |
| `NET-OFF` ( -- ) | |
| `DHCP` ( -- f ) | address, mask, gateway and name server from the net's DHCP server, usually the router; false after 4 tries: then they are as before |
| `MY-IP!` ( ip mask gateway -- ) | the same by hand. Gateway 0: only our own net |
| `MY-IP` `MY-MASK` `MY-GATEWAY` `MY-DNS` ( -- a ) | the variables; `MY-DNS`: who knows the names |
| `MY-MAC` ( -- a ) | the hardware's address, 48 bits. 0: `NET-ON` makes one, `02F6` and the card's serial number. Another one is set before `NET-ON` |
| `.NET` ( -- ) | all of it, the speed, and how many frames were lost or damaged |
| `LINK?` ( -- f ) | is the cable in? |
| `IP` ( a b c d -- ip ), `.IP` ( ip -- ) | `192 168 1 10 IP` is a number of 32 bits, `$C0A8010A` |
| `PING` ( ip -- ) | four times |
| `PING?` ( ip ms -- us -1 \| 0 ) | one, for a program: microseconds, or no answer within ms milliseconds |

## UDP

UDP sends single messages, datagrams, of up to 1,472 bytes. It does not promise that they arrive, nor in which order.

| word | what |
|---|---|
| `UDP-OPEN` ( port -- s ) | opens a port of ours, 0: any free one. s is the socket for the words below; 8 at a time |
| `UDP-CLOSE` ( s -- ) | |
| `UDP-SEND` ( a n ip port s -- f ) | false: it could not go out, as nobody has this address. `$FFFFFFFF` as ip: to everybody in our net |
| `UDP?` ( s -- f ) | has something come? |
| `UDP-RECEIVE` ( a n ms s -- ip port n' -1 \| 0 ) | the next datagram: from whom, and its length; what does not fit into n bytes is thrown away. 0: none within ms milliseconds |
| `UDP-LOST` ( s -- a ) | variable: datagrams lost because 8 were waiting already |

A server that sends everything back:

    : ECHOES ( -- )  7 UDP-OPEN  BEGIN PAD 200 1000 3 PICK UDP-RECEIVE
        IF >R PAD R> 2SWAP 4 PICK UDP-SEND DROP THEN  KEY? UNTIL  UDP-CLOSE ;

`ETH-SEND` ( a n -- f ) sends a whole frame as it is, from the destination's address on, 14 to 1,514 bytes.

## Names and the time

    S" pool.ntp.org" HOST . .                   -1 and its address
    60 TIME-ZONE !  S" pool.ntp.org" NET-TIME . the clock is right (Zurich, winter)

| word | what |
|---|---|
| `HOST` ( a n -- ip -1 \| 0 ) | the address of a name, or of `192.168.1.20` as text. 0: there is none, or no answer |
| `DNS` ( a n -- ip -1 \| 0 ) | the same, names only. It asks `MY-DNS`; nothing is kept, so keep the address yourself |
| `NET-TIME` ( a n -- f ) | sets `NOW` and the clock module from this time server, to the second |
| `TIME-ZONE` ( -- a ) | variable: minutes before the world's time (UTC). 60 in Zurich, 120 in summer: nobody changes it for you |
| `NET-MS` ( -- a ) | variable: how many milliseconds a question waits for its answer, 1000. Most are asked four times |

## Blocks and the kernel from the PC

The board waits first, and shows its address:

    1024 NET-RECEIVE                            send it to 192.168.1.50  (a key: stop)
    NET-INSTALL                                 the same for a kernel

Then on the PC, in `forth`:

    make netblocks FB=source/pwm.fb FIRST=1900 BOARD=192.168.1.50
    make netinstall BOARD=192.168.1.50

They do what `RECEIVE` and `INSTALL` do over the serial port, with the same header and sum: nothing is written before all of it has arrived undamaged. The PC
program is `netsend.py` (TFTP; it needs nothing but Python). **While the board waits, anybody in the net can send;** the sum finds damage, not a bad intention.
It listens only between the word and the end of the file.

## TCP

A connection is a stream of bytes both ways: complete, in order, or it breaks off. Up to 8 at a time, each with 16 KB from the FORTH heap for what comes.

| word | what |
|---|---|
| `TCP-CONNECT` ( ip port -- c \| 0 ) | calls somebody. 0: refused, or no answer within 15 seconds |
| `TCP-LISTEN` ( port -- c ) | waits for one who calls us at this port. For several at a time say it several times |
| `TCP-ACCEPT` ( ms c -- f ) | has one called? Waits ms milliseconds at most |
| `TCP-SEND` ( a n c -- f ) | all n bytes. It comes back when they have arrived; false: the connection is broken, or nothing went on for 30 seconds |
| `TCP-RECEIVE` ( a n ms c -- n' ) | what has come, n bytes at most. 0: nothing within ms milliseconds, or it is over: `TCP-OPEN?` |
| `TCP?` ( c -- n ) | so many bytes have come |
| `TCP-OPEN?` ( c -- f ) | can there be more to receive? |
| `TCP-FROM` ( c -- ip port ) | who is at the other end |
| `TCP-CLOSE` ( c -- ) | always at the end, also of a broken one: it gives the memory back. What still comes is thrown away |
| `.TCP` ( -- ) | the connections |

The first lines of a page of the web (http only: there is no encryption, so no https):

    : LF ( -- )  13 PAD C! 10 PAD 1+ C! PAD 2 2 PICK TCP-SEND DROP ;
    : PAGE ( a n -- )   // the name of the computer
      2DUP HOST 0= ABORT" no such name"  80 TCP-CONNECT DUP 0= ABORT" no answer"   ( a n c )
      S" GET / HTTP/1.0" 2 PICK TCP-SEND DROP LF  S" Host: " 2 PICK TCP-SEND DROP  -ROT 2 PICK TCP-SEND DROP LF LF
      BEGIN PAD 200 1000 3 PICK TCP-RECEIVE PAD SWAP TYPE  DUP TCP-OPEN? 0= UNTIL TCP-CLOSE ;
    S" example.com" PAGE

## What it does not do

- **Everything is readable and anybody can send.** UDP has no passwords; a program must not trust what comes.
- DHCP gives an address for a time, often a day. It is not renewed: say `DHCP` again.
- Packets in several parts (fragments) are thrown away.
- No encryption, no passwords: whatever goes over TCP can be read and changed on the way.
- TCP is a simple one: a piece that arrives too early is thrown away and comes again; at most 4 pieces are under way, after a silence only 1, so a far server is slow; it waits a fixed time before it sends again
  (a quarter of `NET-MS`, then twice as long each time). A connection that is closed is forgotten at once.
- DNS, NTP and DHCP share one buffer: one task at a time.
- `NETWORK KILL` is not allowed: `NET-OFF`.

## How it is made

- **One interrupt**, 6, through the kernel's common handler (`devices.md`): it switches itself off and wakes `NETWORK`, which takes all frames that wait and switches it on again.
- **Sending** has one buffer, `TXB`. From `TX-READY`, which waits for a free send buffer, to `ETH-GO` there is no `PAUSE`; so tasks do not mix their frames,
  and exception 7 does not come. Without the module's clock `TX-READY` gives up after 100 ms.
- **ARP** keeps 16 addresses, the oldest goes first. It asks four times in a second. Whoever asks us is kept, too.
- **An open port** has 12 KB from the FORTH heap: 8 datagrams.
- `UDP-RECEIVE`, ARP and DHCP look once a millisecond.
- **TCP** (`inet.fs`): `NETWORK` takes what comes (`TCP-IN`, through `'TCP-IN`), puts it into the ring of 16 KB and confirms it at once. Sending is done by the task that says
  `TCP-SEND`, from the program's own memory: therefore it waits until all has arrived, and no copy is kept. `TC` is a user variable: the connection a task works at.
- The task is made at the first `NET-ON`; `UNNAMED` in `tasks.fs` does what `TASK` does, without a new word.

Tested: 33 tests for names, time, files and TCP (`inettest.fs`; `make inettest`, about 10 minutes). The first TCP connections have a row of frames from `test.py` at the other
end: damaged, too early, twice, overlapping, for no connection, broken off, with numbers that wrap; what goes out is compared byte by byte. Then both ends are in the computer: 20,000 bytes there
and back, the receiver starting late so that the 16 KB fill up, and 7,000 with every fifth segment lost. A first version sent all pieces again after each silence and choked a slow receiver; now it
begins with one. Eight mistakes put in on purpose are found, two of them after the tests had been sharpened. `netsendcheck.py` tests `netsend.py` with lost, doubled and late datagrams. Not tested: a real name server, time server, or another computer's TCP.

The rest: 31 tests (`nettest.fs`, `make test`). In the test bench the module's chip sends back what goes out, so the computer talks to itself; frames as others would send them, good and damaged ones,
are made by `test.py`. It also reads every frame that went out: checksums, lengths, and each answer byte by byte. A DHCP server runs there as a FORTH task. The tests found that the
broadcast address of a foreign net was taken for ours. Of eight mistakes put in on purpose six were found, the other two after the tests had been sharpened.
Not tested: a real module, cable, router or PC; 10 Mbit/s; how much comes through in a second.
