// crc32.v: Ethernet's checksum (FCS), two bits at a time, as RMII brings them (from flo32's net/crc32.v).
//   CRC-32 of IEEE 802.3, reflected: polynomial EDB88320, as each byte comes with its lowest bit first. It begins at FFFFFFFF.
//   Sending:   behind the last byte follows ~crc, the low byte first.
//   Receiving: with the FCS run through it, too, a good frame leaves DEBB20E3.
module crc32 (
    input  wire [31:0] crc,
    input  wire [1:0]  d,                   // d[0] is the earlier bit
    output wire [31:0] next
);
    wire [31:0] one = (crc[0] ^ d[0]) ? ((crc >> 1) ^ 32'hEDB8_8320) : (crc >> 1);
    assign      next = (one[0] ^ d[1]) ? ((one >> 1) ^ 32'hEDB8_8320) : (one >> 1);
endmodule
