// crc32.v: the Ethernet frame check sequence, a dibit (2 bits) at a time.
//
// The CRC-32 of IEEE 802.3: polynomial 0x04C11DB7, here in its reflected form
// 0xEDB88320, because Ethernet sends each byte least significant bit first. RMII
// brings the bits two at a time, in that order, so the CRC takes them so too: one
// dibit is two steps of the bit-serial CRC, a few gates for each bit of the register
// (a byte at a time would be four times as many, and the FPGA is nearly full).
//
// The register starts at 0xFFFF_FFFF before the first dibit of the destination address.
//   Sending:   after the last data dibit (padding included) the FCS is ~crc, sent
//              low byte first: ~crc[7:0], ~crc[15:8], ~crc[23:16], ~crc[31:24].
//   Receiving: run every dibit through it, the FCS too. A good frame leaves the
//              register at 0xDEBB_20E3 (the "residue"), whatever its length.
//
// Combinational: next = crc after d (d[0] the earlier bit on the wire).

module crc32 (
    input  wire [31:0] crc,
    input  wire [1:0]  d,
    output wire [31:0] next
);
    wire [31:0] s1 = (crc[0] ^ d[0]) ? ((crc >> 1) ^ 32'hEDB8_8320) : (crc >> 1);
    assign      next = (s1[0] ^ d[1]) ? ((s1 >> 1) ^ 32'hEDB8_8320) : (s1 >> 1);
endmodule
