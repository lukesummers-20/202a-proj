module axi_register #(
    parameter int ADDR_WIDTH = 32,
    parameter int DATA_WIDTH = 32
) (
    input  logic                      clk_i,
    input  logic                      rst_n_i,

    // Write address channel
    input  logic [ADDR_WIDTH-1:0]     awaddr_i,
    input  logic                      awvalid_i,
    output logic                      awready_o,

    // Write data channel
    input  logic [DATA_WIDTH-1:0]     wdata_i,
    input  logic                      wvalid_i,
    input  logic [(DATA_WIDTH/8)-1:0] wstrb_i,
    output logic                      wready_o,

    // Write response channel
    output logic [1:0]                bresp_o,
    output logic                      bvalid_o,
    input  logic                      bready_i,

    // Read address channel
    input  logic [ADDR_WIDTH-1:0]     araddr_i,
    input  logic                      arvalid_i,
    output logic                      arready_o,

    // Read data channel
    output logic [DATA_WIDTH-1:0]     rdata_o,
    output logic                      rvalid_o,
    input  logic                      rready_i,
    output logic [1:0]                rresp_o,

    // Hardware interface
    input  logic                      done_i,
    output logic [19:0]               beat_o,
    output logic                      start_o,
    output logic                      writeback_o
);

    // ------------------------------------------------------------------
    // Parameter checks
    // ------------------------------------------------------------------
    initial begin
        if (ADDR_WIDTH < 12)
            $error("axi_register: ADDR_WIDTH must be >= 12");
        if (DATA_WIDTH < 8)
            $error("axi_register: DATA_WIDTH must be >= 8");
    end

    // ------------------------------------------------------------------
    // Local constants
    // ------------------------------------------------------------------
    localparam logic [11:0] OFS_BEAT      = 12'h100;
    localparam logic [11:0] OFS_START     = 12'h200;
    localparam logic [11:0] OFS_DONE      = 12'h300;
    localparam logic [11:0] OFS_WRITEBACK = 12'h400;
    localparam logic [11:0] OFS_ID        = 12'h500;

    localparam logic [31:0] ID_VALUE      = 32'h0001_0001;

    localparam logic [1:0] RESP_OKAY   = 2'b00;
    localparam logic [1:0] RESP_SLVERR = 2'b10;

    // Write FSM states
    localparam logic [1:0] W_ADDR = 2'd0;
    localparam logic [1:0] W_DATA = 2'd1;
    localparam logic [1:0] W_RESP = 2'd2;

    // Read FSM states
    localparam logic R_ADDR = 1'b0;
    localparam logic R_DATA = 1'b1;

    // ------------------------------------------------------------------
    // Internal state
    // ------------------------------------------------------------------
    logic [1:0]            wstate;
    logic [ADDR_WIDTH-1:0] waddr_q;
    logic [1:0]            bresp_q;

    logic                  rstate;
    logic [DATA_WIDTH-1:0] rdata_q;
    logic [1:0]            rresp_q;

    logic [19:0]           beat_q;
    logic                  start_q;
    logic                  writeback_q;
    logic                  done_q;

    // Write-side decode
    logic [11:0]           wr_ofs;
    logic                  wr_full;
    logic                  wr_addr_ok;
    logic                  wr_do;
    logic [1:0]            wr_resp;

    // Read-side combinational decode
    logic [DATA_WIDTH-1:0] rd_next;
    logic [1:0]            rr_next;

    assign wr_ofs    = waddr_q[11:0];
    assign wr_full   = &wstrb_i;
    assign wr_addr_ok = (wr_ofs == OFS_BEAT)      ||
                        (wr_ofs == OFS_START)     ||
                        (wr_ofs == OFS_DONE)      ||
                        (wr_ofs == OFS_WRITEBACK);
    // Write is performed only on a full-strobe write to a writable register
    assign wr_do     = (wstate == W_DATA) && wvalid_i && wr_full && wr_addr_ok;
    // Error on invalid address or write to read-only ID register
    assign wr_resp   = wr_addr_ok ? RESP_OKAY : RESP_SLVERR;

    // ------------------------------------------------------------------
    // Output assignments
    // ------------------------------------------------------------------
    assign awready_o  = (wstate == W_ADDR);
    assign wready_o   = (wstate == W_DATA);
    assign bvalid_o   = (wstate == W_RESP);
    assign bresp_o    = bresp_q;

    assign arready_o  = (rstate == R_ADDR);
    assign rvalid_o   = (rstate == R_DATA);
    assign rdata_o    = rdata_q;
    assign rresp_o    = rresp_q;

    assign beat_o      = beat_q;
    assign start_o     = start_q;
    assign writeback_o = writeback_q;

    // ------------------------------------------------------------------
    // Read decode (combinational, latched on address acceptance)
    // ------------------------------------------------------------------
    always_comb begin
        rd_next = '0;
        rr_next = RESP_SLVERR;
        case (araddr_i[11:0])
            OFS_BEAT: begin
                rd_next = (DATA_WIDTH)'(beat_q);
                rr_next = RESP_OKAY;
            end
            OFS_START: begin
                rd_next = (DATA_WIDTH)'(start_q);
                rr_next = RESP_OKAY;
            end
            OFS_DONE: begin
                rd_next = (DATA_WIDTH)'(done_q);
                rr_next = RESP_OKAY;
            end
            OFS_WRITEBACK: begin
                rd_next = (DATA_WIDTH)'(writeback_q);
                rr_next = RESP_OKAY;
            end
            OFS_ID: begin
                rd_next = (DATA_WIDTH)'(ID_VALUE);
                rr_next = RESP_OKAY;
            end
            default: begin
                rd_next = '0;
                rr_next = RESP_SLVERR;
            end
        endcase
    end

    // ------------------------------------------------------------------
    // Write channel FSM and register updates
    // ------------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_n_i) begin
        if (!rst_n_i) begin
            wstate  <= W_ADDR;
            waddr_q <= '0;
            bresp_q <= RESP_OKAY;
        end else begin
            case (wstate)
                W_ADDR: begin
                    if (awvalid_i) begin
                        waddr_q <= awaddr_i;
                        wstate  <= W_DATA;
                    end
                end

                W_DATA: begin
                    if (wvalid_i) begin
                        bresp_q <= wr_resp;
                        wstate  <= W_RESP;
                    end
                end

                W_RESP: begin
                    if (bready_i) begin
                        wstate <= W_ADDR;
                    end
                end

                default: wstate <= W_ADDR;
            endcase
        end
    end

    // ------------------------------------------------------------------
    // Register storage
    // ------------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_n_i) begin
        if (!rst_n_i) begin
            beat_q      <= '0;
            start_q     <= 1'b0;
            writeback_q <= 1'b0;
            done_q      <= 1'b0;
        end else begin
            // Done: set by hardware, cleared by writing 1 to bit 0
            if (done_i) begin
                done_q <= 1'b1;
            end else if (wr_do && (wr_ofs == OFS_DONE) && wdata_i[0]) begin
                done_q <= 1'b0;
            end

            if (wr_do) begin
                case (wr_ofs)
                    OFS_BEAT: begin
                        beat_q <= 20'(wdata_i);
                    end
                    OFS_START: begin
                        start_q <= wdata_i[0];
                    end
                    OFS_WRITEBACK: begin
                        writeback_q <= wdata_i[0];
                    end
                    default: ;
                endcase
            end
        end
    end

    // ------------------------------------------------------------------
    // Read channel FSM and data latching
    // ------------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_n_i) begin
        if (!rst_n_i) begin
            rstate  <= R_ADDR;
            rdata_q <= '0;
            rresp_q <= RESP_OKAY;
        end else begin
            case (rstate)
                R_ADDR: begin
                    if (arvalid_i) begin
                        rdata_q <= rd_next;
                        rresp_q <= rr_next;
                        rstate  <= R_DATA;
                    end
                end

                R_DATA: begin
                    if (rready_i) begin
                        rstate <= R_ADDR;
                    end
                end

                default: rstate <= R_ADDR;
            endcase
        end
    end

endmodule
