// -----------------------------------------------------------------------------
// Tek portlu DMEM (Wishbone arayuzlu) - BRAM uyumlu
// -----------------------------------------------------------------------------
module memory_2rw_wb(
    input         wb_cyc_i,
    input         wb_stb_i,
    input         wb_we_i,
    input  [31:0] wb_adr_i,
    input  [31:0] wb_dat_i,
    input  [3:0]  wb_sel_i,
    output        wb_stall_o,
    output        wb_ack_o,
    output reg [31:0] wb_dat_o,
    output        wb_err_o,
    input         wb_rst_i,
    input         wb_clk_i
);
    parameter DATA_WIDTH      = 32;
    parameter ADDR_WIDTH      = 10;
    parameter BASE_ADDR       = 32'h0000_F400;
    parameter IMAGE_BASE_ADDR = 32'h0000_7400;
    parameter RAM_BYTES       = 32'h0000_2000;
    parameter MEMFILE         = "";

    localparam RAM_DEPTH = (1 << ADDR_WIDTH);
    localparam [16:0] RAM_END_EXT = {1'b0, BASE_ADDR[15:0]} + {1'b0, RAM_BYTES[15:0]};

    (* ram_style = "block", rw_addr_collision = "yes" *) reg [DATA_WIDTH-1:0] mem [0:RAM_DEPTH-1];

`ifndef SYNTHESIS
    integer i;
    initial begin
        for (i = 0; i < RAM_DEPTH; i = i + 1)
            mem[i] = {DATA_WIDTH{1'b0}};
        if (MEMFILE != "") begin
            $readmemh(MEMFILE, mem);
        end
    end
`else
    initial begin
        if (MEMFILE != "") begin
            $readmemh(MEMFILE, mem);
        end
    end
`endif

    wire [15:0] addr_lo   = wb_adr_i[15:0];
    wire [15:0] image_off = addr_lo - IMAGE_BASE_ADDR[15:0];
    wire hit = RAM_END_EXT[16] ?
               ((addr_lo >= BASE_ADDR[15:0]) || (addr_lo < RAM_END_EXT[15:0])) :
               ((addr_lo >= BASE_ADDR[15:0]) && (addr_lo < RAM_END_EXT[15:0]));
    wire [ADDR_WIDTH-1:0] a = image_off[ADDR_WIDTH+1:2];

    assign wb_stall_o = 1'b0;
    assign wb_err_o   = 1'b0;

    reg ack_q;
    initial begin ack_q = 0; wb_dat_o = 0; end

    // ---- BRAM write ----
    always @(posedge wb_clk_i) begin
        if (wb_cyc_i & wb_stb_i & wb_we_i & hit) begin
            if (wb_sel_i[0]) mem[a][7:0]   <= wb_dat_i[7:0];
            if (wb_sel_i[1]) mem[a][15:8]  <= wb_dat_i[15:8];
            if (wb_sel_i[2]) mem[a][23:16] <= wb_dat_i[23:16];
            if (wb_sel_i[3]) mem[a][31:24] <= wb_dat_i[31:24];
        end
    end

    // ---- BRAM read (separate always block for proper WRITE_FIRST inference) ----
    always @(posedge wb_clk_i) begin
        // Read on any access (write or read) - BRAM WRITE_FIRST mode will
        // ensure that if writing, we get the newly written data
        if (wb_cyc_i & wb_stb_i & hit)
            wb_dat_o <= mem[a];
    end

    // ---- ACK: ayri always blok, async reset OK ----
    always @(posedge wb_clk_i or posedge wb_rst_i) begin
        if (wb_rst_i)
            ack_q <= 1'b0;
        else
            ack_q <= (wb_cyc_i & wb_stb_i & hit) & ~ack_q;
    end

    assign wb_ack_o = ack_q;

endmodule
