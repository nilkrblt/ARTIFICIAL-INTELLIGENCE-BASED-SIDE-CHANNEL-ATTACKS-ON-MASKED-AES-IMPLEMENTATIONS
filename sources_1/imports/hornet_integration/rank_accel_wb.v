`default_nettype none

module rank_accel_wb (
    input  wire        wb_cyc_i,
    input  wire        wb_stb_i,
    input  wire        wb_we_i,
    input  wire [31:0] wb_adr_i,
    input  wire [31:0] wb_dat_i,
    input  wire [3:0]  wb_sel_i,
    output wire        wb_stall_o,
    output wire        wb_ack_o,
    output wire [31:0] wb_dat_o,
    output wire        wb_err_o,
    input  wire        wb_rst_i,
    input  wire        wb_clk_i
);

localparam [3:0]
    REG_CTRL      = 4'd0,   // 0x00
    REG_CORR_KEY  = 4'd1,   // 0x04
    REG_PT_BYTE   = 4'd2,   // 0x08
    REG_DATA_IN   = 4'd3,   // 0x0C
    REG_KEY_IDX   = 4'd4,   // 0x10
    REG_RANK      = 4'd5,   // 0x14
    REG_TRACE_IDX = 4'd6,   // 0x18
    REG_ACC_READ  = 4'd7,   // 0x1C
    REG_MAGIC     = 4'd8;   // 0x20

wire [3:0] reg_sel = wb_adr_i[5:2];

reg        ack_r;
(* keep = "true" *) reg [31:0] rdata;

assign wb_ack_o   = ack_r;
assign wb_stall_o = 1'b0;
assign wb_err_o   = 1'b0;

// Registers
reg [7:0]  correct_key;
reg [7:0]  pt_byte;
reg [7:0]  key_idx;
reg [7:0]  trace_idx;
reg [7:0]  rank_result;
reg        busy;
reg        done_flag;

// FSM states
localparam [2:0]
    FSM_IDLE  = 3'd0,
    FSM_LOAD  = 3'd1,
    FSM_RANK  = 3'd2,
    FSM_DONE  = 3'd3,
    FSM_INIT  = 3'd4;

reg [2:0] fsm_state;
reg [8:0] scan_idx;
reg signed [31:0] ref_val;

// --- DEDICATED RAM BLOCK ---
// Separated to guarantee Block/Distributed RAM inference without "Set/Reset" priority issues
(* ram_style = "distributed" *) reg signed [31:0] acc [0:255];
reg signed [31:0] mem_dout;

wire        mem_we;
wire [7:0]  mem_addr;
wire signed [31:0] mem_din;

assign mem_we = (fsm_state == FSM_INIT) || 
                (fsm_state == FSM_IDLE && wb_cyc_i && wb_stb_i && wb_we_i && !ack_r && (reg_sel == REG_DATA_IN));

assign mem_addr = (fsm_state == FSM_INIT) ? scan_idx[7:0] :
                  (fsm_state == FSM_LOAD) ? correct_key :
                  (fsm_state == FSM_RANK) ? scan_idx[7:0] :
                  key_idx;

assign mem_din = (fsm_state == FSM_INIT) ? 32'sd0 : (mem_dout + $signed(wb_dat_i));

always @(posedge wb_clk_i) begin
    if (mem_we) begin
        acc[mem_addr] <= mem_din;
    end
    mem_dout <= acc[mem_addr];
end
// ----------------------------

always @(posedge wb_clk_i or posedge wb_rst_i) begin
    if (wb_rst_i) begin
        ack_r <= 0;
    end else begin
        ack_r <= (wb_cyc_i & wb_stb_i) & ~ack_r;
    end
end

always @(posedge wb_clk_i or posedge wb_rst_i) begin
    if (wb_rst_i) begin
        correct_key <= 0;
        pt_byte     <= 0;
        key_idx     <= 0;
        trace_idx   <= 0;
        rank_result <= 0;
        busy        <= 0;
        done_flag   <= 0;
        fsm_state   <= FSM_IDLE;
        scan_idx    <= 0;
        ref_val     <= 0;
    end else begin
        // FSM
        case (fsm_state)
        FSM_IDLE: ;
        FSM_LOAD: begin
            // mem_addr is correct_key. mem_dout will have it next cycle.
            fsm_state <= 3'd5; // FSM_LOAD_WAIT
        end
        3'd5: begin // FSM_LOAD_WAIT
            ref_val   <= mem_dout;
            scan_idx  <= 0;
            fsm_state <= FSM_RANK;
        end
        FSM_RANK: begin
            // mem_addr is scan_idx. mem_dout will have it next cycle.
            fsm_state <= 3'd6; // FSM_RANK_WAIT
        end
        3'd6: begin // FSM_RANK_WAIT
            if (mem_dout > ref_val)
                rank_result <= rank_result + 8'd1;
            
            if (scan_idx == 9'd255)
                fsm_state <= FSM_DONE;
            else begin
                scan_idx <= scan_idx + 9'd1;
                fsm_state <= FSM_RANK;
            end
        end
        FSM_DONE: begin
            busy      <= 0;
            done_flag <= 1;
            fsm_state <= FSM_IDLE;
        end
        FSM_INIT: begin
            // mem_we is 1, mem_addr is scan_idx.
            if (scan_idx == 9'd255) begin
                busy      <= 0;
                fsm_state <= FSM_IDLE;
            end else begin
                scan_idx <= scan_idx + 9'd1;
            end
        end
        default: fsm_state <= FSM_IDLE;
        endcase

        // Bus Write (Control registers)
        if (wb_cyc_i && wb_stb_i && wb_we_i && !ack_r) begin
            case (reg_sel)
            REG_CTRL: begin
                if (wb_dat_i[1]) begin
                    fsm_state <= FSM_INIT;
                    scan_idx  <= 0;
                    busy      <= 1;
                    done_flag <= 0;
                end
                else if (wb_dat_i[0] && !busy) begin
                    rank_result <= 0;
                    busy        <= 1;
                    done_flag   <= 0;
                    fsm_state   <= FSM_LOAD;
                end
            end
            REG_CORR_KEY:  correct_key <= wb_dat_i[7:0];
            REG_PT_BYTE:   pt_byte     <= wb_dat_i[7:0];
            REG_KEY_IDX:   key_idx     <= wb_dat_i[7:0];
            REG_TRACE_IDX: trace_idx   <= wb_dat_i[7:0];
            default: ;
            endcase
        end
    end
end

always @(*) begin
    case (reg_sel)
    REG_CTRL:      rdata = {30'b0, done_flag, busy};
    REG_CORR_KEY:  rdata = {24'b0, correct_key};
    REG_PT_BYTE:   rdata = {24'b0, pt_byte};
    REG_DATA_IN:   rdata = 32'b0;
    REG_KEY_IDX:   rdata = {24'b0, key_idx};
    REG_RANK:      rdata = {24'b0, rank_result};
    REG_TRACE_IDX: rdata = {24'b0, trace_idx};
    REG_ACC_READ:  rdata = mem_dout;
    REG_MAGIC:     rdata = 32'hDEADBEEF; // Debug test
    default:       rdata = 32'b0;
    endcase
end

assign wb_dat_o = rdata;

endmodule
`default_nettype wire
