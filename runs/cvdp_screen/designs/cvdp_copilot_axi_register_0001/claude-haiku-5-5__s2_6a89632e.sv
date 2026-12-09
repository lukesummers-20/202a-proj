// ============================================================================
// Module: axi_register
// Description: Configurable AXI4-Lite slave exposing a 20-bit beat counter,
//              start/done/writeback control bits, and a read-only ID register.
// ============================================================================
module axi_register #(
    parameter int ADDR_WIDTH = 32,
    parameter int DATA_WIDTH = 32
) (
    input  logic                         clk_i,
    input  logic                         rst_n_i,

    // Write address channel
    input  logic [ADDR_WIDTH-1:0]        awaddr_i,
    input  logic                         awvalid_i,
    output logic                         awready_o,

    // Write data channel
    input  logic [DATA_WIDTH-1:0]        wdata_i,
    input  logic [(DATA_WIDTH/8)-1:0]    wstrb_i,
    input  logic                         wvalid_i,
    output logic                         wready_o,

    // Write response channel
    output logic [1:0]                   bresp_o,
    output logic                         bvalid_o,
    input  logic                         bready_i,

    // Read address channel
    input  logic [ADDR_WIDTH-1:0]        araddr_i,
    input  logic                         arvalid_i,
    output logic                         arready_o,

    // Read data channel
    output logic [DATA_WIDTH-1:0]        rdata_o,
    output logic                         rvalid_o,
    input  logic                         rready_i,
    output logic [1:0]                   rresp_o,

    // Hardware interface
    input  logic                         done_i,
    output logic [19:0]                  beat_o,
    output logic                         start_o,
    output logic                         writeback_o
);

    // ------------------------------------------------------------------------
    // Parameter sanity checks (elaboration time)
    // ------------------------------------------------------------------------
    generate
        if (ADDR_WIDTH < 12) begin : g_chk_addr
            $error("axi_register: ADDR_WIDTH must be >= 12");
        end
        if (DATA_WIDTH < 8) begin : g_chk_data
            $error("axi_register: DATA_WIDTH must be >= 8");
        end
    endgenerate

    // ------------------------------------------------------------------------
    // Local constants
    // ------------------------------------------------------------------------
    localparam int STRB_W = DATA_WIDTH / 8;

    localparam logic [11:0] REG_BEAT      = 12'h100;
    localparam logic [11:0] REG_START     = 12'h200;
    localparam logic [11:0] REG_DONE      = 12'h300;
    localparam logic [11:0] REG_WRITEBACK = 12'h400;
    localparam logic [11:0] REG_ID        = 12'h500;

    localparam logic [31:0] ID_VALUE      = 32'h0001_0001;

    localparam logic [1:0] RESP_OKAY   = 2'b00;
    localparam logic [1:0] RESP_SLVERR = 2'b10;

    // ------------------------------------------------------------------------
    // Internal state
    // ------------------------------------------------------------------------
    // Write channel bookkeeping
    logic                  aw_got;
    logic                  w_got;
    logic [ADDR_WIDTH-1:0] awaddr_q;
    logic [DATA_WIDTH-1:0] wdata_q;
    logic [STRB_W-1:0]     wstrb_q;
    logic                  bvalid_q;
    logic [1:0]            bresp_q;

    // Read channel bookkeeping
    logic                  rvalid_q;
    logic [DATA_WIDTH-1:0] rdata_q;
    logic [1:0]            rresp_q;

    // Register state
    logic [19:0]           beat_q;
    logic                  start_q;
    logic                  done_q;
    logic                  writeback_q;

    // Combinational write-path signals
    logic                  aw_fire;
    logic                  w_fire;
    logic                  aw_have;
    logic                  w_have;
    logic                  wr_do;
    logic [ADDR_WIDTH-1:0] wr_addr;
    logic [DATA_WIDTH-1:0] wr_data;
    logic [STRB_W-1:0]     wr_strb;
    logic [11:0]           wr_off;
    logic                  wr_full;
    logic                  wr_ok;
    logic [1:0]            wr_resp;

    // Combinational read-path signals
    logic                  ar_fire;
    logic [11:0]           rd_off;
    logic [DATA_WIDTH-1:0] rd_data_c;
    logic                  rd_ok;

    // ------------------------------------------------------------------------
    // Output assignments
    // ------------------------------------------------------------------------
    assign bvalid_o   = bvalid_q;
    assign bresp_o    = bresp_q;
    assign rvalid_o   = rvalid_q;
    assign rdata_o    = rdata_q;
    assign rresp_o    = rresp_q;
    assign beat_o     = beat_q;
    assign start_o    = start_q;
    assign writeback_o = writeback_q;

    // ------------------------------------------------------------------------
    // Write channel handshake logic
    // ------------------------------------------------------------------------
    // Accept a new write only when no response is pending and the previous
    // address/data phase has been consumed.
    assign awready_o = !aw_got && !bvalid_q;
    assign wready_o  = !w_got  && !bvalid_q;

    assign aw_fire = awvalid_i && awready_o;
    assign w_fire  = wvalid_i  && wready_o;

    assign aw_have = aw_got || aw_fire;
    assign w_have  = w_got  || w_fire;

    // Execute the write once both address and data are available
    assign wr_do = aw_have && w_have;

    // Use stored values if captured in an earlier cycle, otherwise live inputs
    assign wr_addr = aw_got ? awaddr_q : awaddr_i;
    assign wr_data = w_got  ? wdata_q  : wdata_i;
    assign wr_strb = w_got  ? wstrb_q  : wstrb_i;

    assign wr_off  = wr_addr[11:0];
    assign wr_full = &wr_strb;

    always_comb begin
        case (wr_off)
            REG_BEAT, REG_START, REG_DONE, REG_WRITEBACK: wr_ok = 1'b1;
            default:                                      wr_ok = 1'b0; // includes ID (RO) and invalid
        endcase
    end

    assign wr_resp = wr_ok ? RESP_OKAY : RESP_SLVERR;

    // ------------------------------------------------------------------------
    // Read channel handshake logic
    // ------------------------------------------------------------------------
    assign arready_o = !rvalid_q;
    assign ar_fire   = arvalid_i && arready_o;
    assign rd_off    = araddr_i[11:0];

    always_comb begin
        rd_data_c = '0;
        rd_ok     = 1'b1;
        case (rd_off)
            REG_BEAT:      rd_data_c = DATA_WIDTH'(beat_q);
            REG_START:     rd_data_c = DATA_WIDTH'(start_q);
            REG_DONE:      rd_data_c = DATA_WIDTH'(done_q);
            REG_WRITEBACK: rd_data_c = DATA_WIDTH'(writeback_q);
            REG_ID:        rd_data_c = DATA_WIDTH'(ID_VALUE);
            default: begin
                rd_data_c = '0;
                rd_ok     = 1'b0;
            end
        endcase
    end

    // ------------------------------------------------------------------------
    // Sequential logic
    // ------------------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_n_i) begin
        if (!rst_n_i) begin
            aw_got      <= 1'b0;
            w_got       <= 1'b0;
            awaddr_q    <= '0;
            wdata_q     <= '0;
            wstrb_q     <= '0;
            bvalid_q    <= 1'b0;
            bresp_q     <= RESP_OKAY;

            rvalid_q    <= 1'b0;
            rdata_q     <= '0;
            rresp_q     <= RESP_OKAY;

            beat_q      <= '0;
            start_q     <= 1'b0;
            done_q      <= 1'b0;
            writeback_q <= 1'b0;
        end else begin
            // ---------------- Write address/data capture ----------------
            if (aw_fire) begin
                aw_got   <= 1'b1;
                awaddr_q <= awaddr_i;
            end

            if (w_fire) begin
                w_got   <= 1'b1;
                wdata_q <= wdata_i;
                wstrb_q <= wstrb_i;
            end

            // ---------------- Write execution and response --------------
            if (wr_do) begin
                aw_got   <= 1'b0;
                w_got    <= 1'b0;
                bvalid_q <= 1'b1;
                bresp_q  <= wr_resp;
            end else if (bvalid_q && bready_i) begin
                bvalid_q <= 1'b0;
            end

            // ---------------- Register updates --------------------------
            // Only full-strobe writes modify registers; partial writes are
            // acknowledged but leave state unchanged.
            if (wr_do && wr_full) begin
                case (wr_off)
                    REG_BEAT:      beat_q      <= 20'(wr_data);
                    REG_START:     start_q     <= wr_data[0];
                    REG_WRITEBACK: writeback_q <= wr_data[0];
                    default: ;
                endcase
            end

            // Done status: hardware event sets it, software write-1 clears it.
            // Hardware set takes priority over software clear.
            if (done_i) begin
                done_q <= 1'b1;
            end else if (wr_do && wr_full && (wr_off == REG_DONE) && wr_data[0]) begin
                done_q <= 1'b0;
            end

            // ---------------- Read execution and response ---------------
            if (ar_fire) begin
                rvalid_q <= 1'b1;
                rdata_q  <= rd_data_c;
                rresp_q  <= rd_ok ? RESP_OKAY : RESP_SLVERR;
            end else if (rvalid_q && rready_i) begin
                rvalid_q <= 1'b0;
            end
        end
    end

endmodule
