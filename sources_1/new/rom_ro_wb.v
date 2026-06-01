`timescale 1ns/1ps
// Wishbone Read-Only ROM - BRAM uyumlu
module rom_ro_wb #(
  parameter MEMFILE   = "uart_main.mem",
  parameter BASE_ADDR = 32'h00007400,
  parameter WORDS     = 16384,
  parameter MEM_BYTES = 64*1024
)(
  input  wb_cyc_i, input wb_stb_i, input wb_we_i,
  input  [31:0] wb_adr_i, input [3:0] wb_sel_i, input [31:0] wb_dat_i,
  output wb_stall_o, output reg wb_ack_o, output reg [31:0] wb_dat_o,
  output wb_err_o, input wb_rst_i, input wb_clk_i
);

  (* rom_style = "block" *)
  reg [31:0] rom [0:WORDS-1];

  initial begin
    $display("ROMRO: loading %s ...", MEMFILE);
    $readmemh(MEMFILE, rom);
  end

  assign wb_stall_o = 1'b0;
  assign wb_err_o   = 1'b0;
  initial begin wb_ack_o = 0; wb_dat_o = 0; end

  wire hit        = (wb_adr_i >= BASE_ADDR) && (wb_adr_i < (BASE_ADDR + MEM_BYTES));
  wire [13:0] word_idx = (wb_adr_i - BASE_ADDR) >> 2;

  // ---- BRAM read: async reset YOK ----
  always @(posedge wb_clk_i) begin
    if (wb_cyc_i & wb_stb_i & hit)
      wb_dat_o <= rom[word_idx];
  end

  // ---- ACK: ayri blok, async reset OK ----
  always @(posedge wb_clk_i or posedge wb_rst_i) begin
    if (wb_rst_i)
      wb_ack_o <= 1'b0;
    else
      wb_ack_o <= (wb_cyc_i & wb_stb_i & hit) ? 1'b1 : 1'b0;
  end

endmodule
