`timescale 1ns/1ps
// -----------------------------------------------------------------------------
// Instruction ROM (.mem file) - Combinational read, kucuk boyut
// BASE_ADDR = 0x0000_7400
// -----------------------------------------------------------------------------
module inst_mem #(
    parameter BASE_ADDR = 32'h0000_7400,
    parameter WORDS     = 16384,
    parameter ADDR_BITS = 14,
    parameter MEMFILE   = "C:/Users/EAdal/Downloads/bitirme_2/bitirme/bitirme/kurtarma2/kurtarma2/project_2/project_2.srcs/sources_1/imports/fw_hello_uart/sca_attack.mem"
)(
    input  wire [31:0] addr,   // PC (byte address)
    output wire [31:0] data    // 0-cycle combinational ROM output
);

    (* rom_style = "distributed", ram_style = "distributed" *)
    reg [31:0] mem_w [0:WORDS-1];

    initial begin
        $readmemh(MEMFILE, mem_w);
    end

    wire [31:0] off = addr - BASE_ADDR;
    wire        hit = (addr >= BASE_ADDR) && (off < (WORDS << 2));
    wire [ADDR_BITS-1:0] idx = off[ADDR_BITS+1:2];

    assign data = hit ? mem_w[idx] : 32'h00000013;  // NOP

endmodule
