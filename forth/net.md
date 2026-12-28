# The network

`net.fs`, part of the kernel: COLD compiles it. Ethernet with ARP, IPv4, ping, UDP and DHCP; no TCP, no names (DNS) yet. Tried in simulation only. The module and its
wires: `../net/net.md`.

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
| `DHCP` ( -- f ) | address, mask and gateway from the net's DHCP server, usually the router; false after 4 tries: then they are as before |
| `MY-IP!` ( ip mask gateway -- ) | the same by hand. Gateway 0: only our own net |
| `MY-IP` `MY-MASK` `MY-GATEWAY` ( -- a ) | the variables |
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

## What it does not do

- **Everything is readable and anybody can send.** UDP has no passwords; a program must not trust what comes.
- DHCP gives an address for a time, often a day. It is not renewed: say `DHCP` again.
- Packets in several parts (fragments) are thrown away.
- `NETWORK KILL` is not allowed: `NET-OFF`.

## How it is made

- **One interrupt**, 6, through the kernel's common handler (`devices.md`): it switches itself off and wakes `NETWORK`, which takes all frames that wait and switches it on again.
- **Sending** has one buffer, `TXB`. From `TX-READY`, which waits for a free send buffer, to `ETH-GO` there is no `PAUSE`; so tasks do not mix their frames,
  and exception 7 does not come. Without the module's clock `TX-READY` gives up after 100 ms.
- **ARP** keeps 16 addresses, the oldest goes first. It asks four times in a second. Whoever asks us is kept, too.
- **An open port** has 12 KB from the FORTH heap: 8 datagrams.
- `UDP-RECEIVE`, ARP and DHCP look once a millisecond.
- The task is made at the first `NET-ON`; `UNNAMED` in `tasks.fs` does what `TASK` does, without a new word.

Tested: 31 tests (`nettest.fs`). In the test bench the module's chip sends back what goes out, so the computer talks to itself; frames as others would send them, good and damaged ones,
are made by `test.py`. It also reads every frame that went out: checksums, lengths, and each answer byte by byte. A DHCP server runs there as a FORTH task. The tests found that the
broadcast address of a foreign net was taken for ours. Of eight mistakes put in on purpose six were found, the other two after the tests had been sharpened.
Not tested: a real module, cable, router or PC; 10 Mbit/s; how much comes through in a second.
