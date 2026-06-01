`timescale 1ns/1ps
// Force Recompile 1

module fpga_top #(
  parameter integer CLK_FREQ_HZ = 20_000_000
)(
    input  wire M100_clk_i,
    input  wire reset_i,
    input  wire rx_i,
    output wire tx_o,
    output wire led1, led2, led4
);

  localparam [31:0] ROM_BASE    = 32'h0000_7400;
  localparam [31:0] ROM_BYTES   = 32'h0000_8000;
  localparam [31:0] RAM_BASE    = 32'h0000_F400;
  localparam [31:0] RAM_BYTES   = 32'h0000_2000;
  localparam [31:0] IMAGE_BYTES = 32'h0001_0000;
  localparam [31:0] MTIME_BASE  = 32'h0000_0800;
  localparam [31:0] UART0_BASE  = 32'h0000_03F8;
  localparam [31:0] UART1_BASE  = 32'h0000_4020;
  localparam [31:0] LOADER_BASE = 32'h0000_4040;
  localparam [31:0] SCA_BASE    = 32'h0000_4000;
  localparam [16:0] RAM_END_EXT = {1'b0, RAM_BASE[15:0]} + {1'b0, RAM_BYTES[15:0]};
`ifdef SIM_CHECK
  localparam integer POR_CYCLES = 8;
`else
  localparam integer POR_CYCLES = 1024;
`endif

  // Clock Generation
  reg [2:0] clk_div = 0;
  always @(posedge M100_clk_i) begin
    if (clk_div == 4) clk_div <= 0;
    else              clk_div <= clk_div + 1;
  end
  
  reg clk_20mhz_raw;
  always @(posedge M100_clk_i) begin
      if (clk_div < 2) clk_20mhz_raw <= 1'b1;
      else             clk_20mhz_raw <= 1'b0;
  end

  wire clk;
  generate
    if (CLK_FREQ_HZ == 40_000_000) assign clk = M100_clk_i;
    else                           assign clk = clk_20mhz_raw;
  endgenerate

  // Reset Logic
  // Keep loader for UART monitoring/LEDs, but do not let it reset the core.
  // Use a local power-on reset so startup is deterministic even if the external button is noisy.
  wire loader_rstn;
  reg [15:0] por_cnt = 16'd0;
  reg por_done = 1'b0;
  always @(posedge clk) begin
    if (!por_done) begin
      por_cnt <= por_cnt + 16'd1;
      if (por_cnt == POR_CYCLES - 1)
        por_done <= 1'b1;
    end
  end
  wire rst_hi = ~por_done;
  wire core_rst_hi = rst_hi;

  // WISHBONE SINYALLERI
  wire        data_wb_cyc_o;
  wire        data_wb_stb_o;
  wire        data_wb_we_o;
  wire [31:0] data_wb_adr_o;
  wire [31:0] data_wb_dat_o;
  wire [3:0]  data_wb_sel_o;
  wire        data_wb_stall_i;
  wire        data_wb_ack_i;
  wire [31:0] data_wb_dat_i;
  wire        data_wb_err_i;

  wire        mtip;
  wire        rx_irq_o;
  wire [7:0]  rx_byte;
  wire        irq_ack_o;

  // CORE
  core_wb #(
    .reset_vector(ROM_BASE),
    .MEMFILE("C:/Users/EAdal/Downloads/bitirme_2/bitirme/bitirme/kurtarma2/kurtarma2/project_2/project_2.srcs/sources_1/imports/fw_hello_uart/sca_attack.mem")
  ) core0 (
    .reset_i         (core_rst_hi),
    .clk_i           (clk),
    .data_wb_cyc_o   (data_wb_cyc_o),
    .data_wb_stb_o   (data_wb_stb_o),
    .data_wb_we_o    (data_wb_we_o),
    .data_wb_adr_o   (data_wb_adr_o),
    .data_wb_dat_o   (data_wb_dat_o),
    .data_wb_sel_o   (data_wb_sel_o),
    .data_wb_stall_i (data_wb_stall_i),
    .data_wb_ack_i   (data_wb_ack_i),
    .data_wb_dat_i   (data_wb_dat_i),
    .data_wb_err_i   (data_wb_err_i),
    .data_wb_rst_i   (core_rst_hi),
    .data_wb_clk_i   (clk),
    .meip_i          (1'b0),
    .mtip_i          (mtip),
    .msip_i          (1'b0),
    .fast_irq_i      ({15'b0, rx_irq_o}),
    .irq_ack_o       (irq_ack_o)
  );

  // ============= SIMPLIFIED ADDRESS DECODER =============
  // Use lower 16 bits for decoding, ignore upper bits (firmware uses 0x3D1xxx etc)
  wire [15:0] addr_lo = data_wb_adr_o[15:0];
  
  // UART: 0x03F8-0x03FF OR 0x8010-0x8017
  wire sel_uart  = ((addr_lo >= UART0_BASE[15:0]) && (addr_lo <= (UART0_BASE[15:0] + 16'h0007))) ||
                   ((addr_lo >= UART1_BASE[15:0]) && (addr_lo <= (UART1_BASE[15:0] + 16'h0007)));
  
  // ROM: 0x7400-0xF3FF (exclude UART, SCA, LOADER regions inside this range)
  wire sel_rom   = (addr_lo >= ROM_BASE[15:0]) && (addr_lo < (ROM_BASE[15:0] + ROM_BYTES[15:0])) && !sel_uart && !sel_sca && !sel_loader;
  
  // MTIME: 0x0800-0x080F  
  wire sel_mtime = (addr_lo >= MTIME_BASE[15:0]) && (addr_lo <= (MTIME_BASE[15:0] + 16'h000F));
  
  // LOADER: 0x8018-0x801B
  wire sel_loader = (addr_lo >= LOADER_BASE[15:0]) && (addr_lo <= (LOADER_BASE[15:0] + 16'h0003));

  // SCA ACCELERATOR: 0x4000-0x403F
  wire sel_sca = (addr_lo >= 16'h4000) && (addr_lo <= 16'h403F);
  
  // MEMORY: 0xF400-0x113FF wraps in the lower 16-bit decode space.
  // Exclude all peripheral regions that fall inside the wrap-around zone
  wire sel_mem_raw = RAM_END_EXT[16] ?
                     ((addr_lo >= RAM_BASE[15:0]) || (addr_lo < RAM_END_EXT[15:0])) :
                     ((addr_lo >= RAM_BASE[15:0]) && (addr_lo < RAM_END_EXT[15:0]));
  wire sel_mem = sel_mem_raw && !sel_uart && !sel_mtime && !sel_sca && !sel_loader;

  wire wb_cyc_mem    = data_wb_cyc_o & sel_mem;   wire wb_stb_mem    = data_wb_stb_o & sel_mem;
  wire wb_cyc_rom    = data_wb_cyc_o & sel_rom;   wire wb_stb_rom    = data_wb_stb_o & sel_rom;
  wire wb_cyc_mtime  = data_wb_cyc_o & sel_mtime; wire wb_stb_mtime  = data_wb_stb_o & sel_mtime;
  wire wb_cyc_uart   = data_wb_cyc_o & sel_uart;  wire wb_stb_uart   = data_wb_stb_o & sel_uart;
  wire wb_cyc_loader = data_wb_cyc_o & sel_loader;wire wb_stb_loader = data_wb_stb_o & sel_loader;
  wire wb_cyc_sca    = data_wb_cyc_o & sel_sca;   wire wb_stb_sca    = data_wb_stb_o & sel_sca;

  wire [31:0] dati_mem, dati_rom, dati_mtime, dati_uart, dati_loader, dati_sca;
  wire ack_mem, ack_rom, ack_mtime, ack_uart, ack_loader, ack_sca;
  wire stall_mem, stall_rom, stall_mtime, stall_uart, stall_loader, stall_sca;
  wire err_mem, err_rom, err_mtime, err_uart, err_loader, err_sca;

  wire [31:0] wb_adr_masked = {16'h0000, addr_lo};

  // WISHBONE Arayuzu Icin Multiplexer
  (* keep = "true", dont_touch = "true" *) assign data_wb_dat_i = sel_sca ? dati_sca : sel_mem ? dati_mem : sel_rom ? dati_rom : sel_mtime ? dati_mtime : sel_uart ? dati_uart : sel_loader ? dati_loader : 32'h0;
  assign data_wb_ack_i = (sel_sca & ack_sca) | (sel_mem & ack_mem) | (sel_rom & ack_rom) | (sel_mtime & ack_mtime) | (sel_uart & ack_uart) | (sel_loader & ack_loader);
  assign data_wb_stall_i = (sel_sca & stall_sca) | (sel_mem & stall_mem) | (sel_rom & stall_rom) | (sel_mtime & stall_mtime) | (sel_uart & stall_uart) | (sel_loader & stall_loader);
  assign data_wb_err_i = (sel_sca & err_sca) | (sel_mem & err_mem) | (sel_rom & err_rom) | (sel_mtime & err_mtime) | (sel_uart & err_uart) | (sel_loader & err_loader);

  memory_2rw_wb #(
    .MEMFILE ("C:/Users/EAdal/Downloads/bitirme_2/bitirme/bitirme/kurtarma2/kurtarma2/project_2/project_2.srcs/sources_1/imports/fw_hello_uart/sca_attack.mem"),
    .BASE_ADDR(RAM_BASE),
    .IMAGE_BASE_ADDR(ROM_BASE),
    .RAM_BYTES(RAM_BYTES),
    .ADDR_WIDTH(14)
  ) u_dmem (
    .wb_cyc_i(wb_cyc_mem), .wb_stb_i(wb_stb_mem), .wb_we_i(data_wb_we_o), .wb_adr_i(wb_adr_masked), .wb_dat_i(data_wb_dat_o), .wb_sel_i(data_wb_sel_o),
    .wb_stall_o(stall_mem), .wb_ack_o(ack_mem), .wb_dat_o(dati_mem), .wb_err_o(err_mem), .wb_rst_i(rst_hi), .wb_clk_i(clk)
  );

  rom_ro_wb #(
    .MEMFILE("C:/Users/EAdal/Downloads/bitirme_2/bitirme/bitirme/kurtarma2/kurtarma2/project_2/project_2.srcs/sources_1/imports/fw_hello_uart/sca_attack.mem"),
    .BASE_ADDR(ROM_BASE),
    .WORDS(16384),
    .MEM_BYTES(IMAGE_BYTES)
  ) u_rom (
    .wb_cyc_i(wb_cyc_rom), .wb_stb_i(wb_stb_rom), .wb_we_i(1'b0), .wb_adr_i(wb_adr_masked), .wb_sel_i(data_wb_sel_o), .wb_dat_i(32'h0),
    .wb_stall_o(stall_rom), .wb_ack_o(ack_rom), .wb_dat_o(dati_rom), .wb_err_o(err_rom), .wb_rst_i(rst_hi), .wb_clk_i(clk)
  );

  mtime_registers_wb u_mtime (
    .wb_cyc_i(wb_cyc_mtime), .wb_stb_i(wb_stb_mtime), .wb_we_i(data_wb_we_o), .wb_adr_i(wb_adr_masked), .wb_dat_i(data_wb_dat_o), .wb_sel_i(data_wb_sel_o),
    .wb_stall_o(stall_mtime), .wb_ack_o(ack_mtime), .wb_dat_o(dati_mtime), .wb_err_o(err_mtime), .wb_rst_i(rst_hi), .wb_clk_i(clk), .mtip_o(mtip)
  );

  uart_wb #(.SYS_CLK_FREQ(CLK_FREQ_HZ), .BAUD(115200)) u_uart (
    .wb_cyc_i(wb_cyc_uart), .wb_stb_i(wb_stb_uart), .wb_we_i(data_wb_we_o), .wb_adr_i(wb_adr_masked), .wb_dat_i(data_wb_dat_o), .wb_sel_i(data_wb_sel_o),
    .wb_stall_o(stall_uart), .wb_ack_o(ack_uart), .wb_dat_o(dati_uart), .wb_err_o(err_uart), .wb_rst_i(rst_hi), .wb_clk_i(clk),
    .rx_i(rx_i), .tx_o(tx_o), .rx_byte_o(rx_byte), .rx_irq_o(rx_irq_o)
  );

  loader_wb #(.SYS_CLK_FREQ(CLK_FREQ_HZ)) u_loader (
    .wb_cyc_i(wb_cyc_loader), .wb_stb_i(wb_stb_loader), .wb_we_i(data_wb_we_o), .wb_adr_i(wb_adr_masked), .wb_dat_i(data_wb_dat_o), .wb_sel_i(data_wb_sel_o),
    .wb_stall_o(stall_loader), .wb_ack_o(ack_loader), .wb_dat_o(dati_loader), .wb_err_o(err_loader), .wb_rst_i(rst_hi), .wb_clk_i(clk),
    .uart_rx_byte(rx_byte), .uart_rx_irq(rx_irq_o), .reset_o(loader_rstn), .led1(led1), .led2(led2), .led4(led4)
  );

  // SCA RANK ACCELERATOR
  rank_accel_wb u_sca (
    .wb_cyc_i(wb_cyc_sca), .wb_stb_i(wb_stb_sca), .wb_we_i(data_wb_we_o), .wb_adr_i(wb_adr_masked), .wb_dat_i(data_wb_dat_o), .wb_sel_i(data_wb_sel_o),
    .wb_stall_o(stall_sca), .wb_ack_o(ack_sca), .wb_dat_o(dati_sca), .wb_err_o(err_sca), .wb_rst_i(rst_hi), .wb_clk_i(clk)
  );

endmodule




