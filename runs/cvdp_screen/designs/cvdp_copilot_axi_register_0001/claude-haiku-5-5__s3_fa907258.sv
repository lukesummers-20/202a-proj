module axi_register #(
    parameter int ADDR_WIDTH = 32,
    parameter int DATA_WIDTH = 32
) (
    input  logic                       clk_i,
    input  logic                       rst_n_i,

    // Write address channel
    input  logic [ADDR_WIDTH-1:0]      awaddr_i,
    input  logic                       awvalid_i,
    output logic                       awready_o,

    // Write data channel
    input  logic [DATA_WIDTH-1:0]      wdata_i,
    input  logic                       wvalid_i,
    input  logic [(DATA_WIDTH/8)-1:0]  wstrb_i,
    output logic                       wready_o,

    // Write response channel
    output logic [1:0]                 bresp_o,
    output logic                       bvalid_o,
    input  logic                       bready_i,

    // Read address channel
    input  logic [ADDR_WIDTH-1:0]      araddr_i,
    input  logic                       arvalid_i,
    output logic                       arready_o,

    // Read data channel
    output logic [DATA_WIDTH-1:0]      rdata_o,
    output logic                       rvalid_o,
    output logic [1:0]                 rresp_o,
    input  logic                       rready_i,

    // Hardware interface
    input  logic                       done_i,
    output logic [19:0]                beat_o,
    output logic                       start_o,
    output logic                       writeback_o
);

    // -------------------------------------------------------------------------
    // Elaboration-time parameter checks
    // -------------------------------------------------------------------------
    generate
        if (ADDR_WIDTH < 12) begin : g_chk_addr
            $error("axi_register: ADDR_WIDTH must be >= 12");
        end
        if (DATA_WIDTH < 8) begin : g_chk_data
            $error("axi_register: DATA_WIDTH must be >= 8");
        end
    endgenerate

    // -------------------------------------------------------------------------
    // Local parameters
    // -------------------------------------------------------------------------
    localparam int                    STRB_WIDTH = DATA_WIDTH / 8;
    localparam logic [11:0]           ADDR_BEAT  = 12'h100;
    localparam logic [11:0]           ADDR_START = 12'h200;
    localparam logic [11:0]           ADDR_DONE  = 12'h300;
    localparam logic [11:0]           ADDR_WB    = 12'h400;
    localparam logic [11:0]           ADDR_ID    = 12'h500;
    localparam logic [31:0]           ID_VALUE   = 32'h0001_0001;
    localparam logic [1:0]            RESP_OKAY  = 2'b00;
    localparam logic [1:0]            RESP_SLVERR = 2'b10;

    // -------------------------------------------------------------------------
    // Internal state
    // -------------------------------------------------------------------------
    // Write path
    logic                    aw_got;
    logic                    w_got;
    logic [11:0]             wr_addr_q;
    logic [DATA_WIDTH-1:0]   wdata_q;
    logic [STRB_WIDTH-1:0]   wstrb_q;
    logic                    bvalid_q;
    logic [1:0]              bresp_q;

    // Read path
    logic                    rd_pend;
    logic [11:0]             rd_addr_q;
    logic                    rvalid_q;
    logic [DATA_WIDTH-1:0]   rdata_q;
    logic [1:0]              rresp_q;

    // Registers
    logic [19:0]             beat_q;
    logic                    start_q;
    logic                    done_q;
    logic                    wb_q;

    // Combinational helpers
    logic                    wr_exec;
    logic                    full_wr;
    logic [DATA_WIDTH-1:0]   rd_value;
    logic [1:0]              rd_resp;

    // -------------------------------------------------------------------------
    // Handshake ready signals
    // -------------------------------------------------------------------------
    assign awready_o  = ~aw_got & ~bvalid_q;
    assign wready_o   = ~w_got  & ~bvalid_q;
    assign arready_o  = ~rd_pend & ~rvalid_q;

    assign wr_exec    = aw_got & w_got & ~bvalid_q;
    assign full_wr    = &wstrb_q;

    assign bvalid_o   = bvalid_q;
    assign bresp_o    = bresp_q;
    assign rvalid_o   = rvalid_q;
    assign rdata_o    = rdata_q;
    assign rresp_o    = rresp_q;

    assign beat_o     = beat_q;
    assign start_o    = start_q;
    assign writeback_o = wb_q;

    // -------------------------------------------------------------------------
    // Read data mux (decodes latched read address)
    // -------------------------------------------------------------------------
    always_comb begin
        rd_value = '0;
        rd_resp  = RESP_OKAY;
        case (rd_addr_q)
            ADDR_BEAT:  rd_value = DATA_WIDTH'(beat_q);
            ADDR_START: rd_value = DATA_WIDTH'(start_q);
            ADDR_DONE:  rd_value = DATA_WIDTH'(done_q | done_i);
            ADDR_WB:    rd_value = DATA_WIDTH'(wb_q);
            ADDR_ID:    rd_value = DATA_WIDTH'(ID_VALUE);
            default: begin
                rd_value = '0;
                rd_resp  = RESP_SLVERR;
            end
        endcase
    end

    // -------------------------------------------------------------------------
    // Sequential logic: write path, read path, and registers
    // -------------------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_n_i) begin
        if (!rst_n_i) begin
            aw_got    <= 1'b0;
            w_got     <= 1'b0;
            wr_addr_q <= '0;
            wdata_q   <= '0;
            wstrb_q   <= '0;
            bvalid_q  <= 1'b0;
            bresp_q   <= RESP_OKAY;

            rd_pend   <= 1'b0;
            rd_addr_q <= '0;
            rvalid_q  <= 1'b0;
            rdata_q   <= '0;
            rresp_q   <= RESP_OKAY;

            beat_q    <= '0;
            start_q   <= 1'b0;
            done_q    <= 1'b0;
            wb_q      <= 1'b0;
        end else begin
            // ---------------- Write address/data capture ----------------
            if (awvalid_i && awready_o) begin
                aw_got    <= 1'b1;
                wr_addr_q <= awaddr_i[11:0];
            end

            if (wvalid_i && wready_o) begin
                w_got   <= 1'b1;
                wdata_q <= wdata_i;
                wstrb_q <= wstrb_i;
            end

            // ---------------- Write response handshake ----------------
            if (bvalid_q && bready_i)
                bvalid_q <= 1'b0;

            // ---------------- Write execution ----------------
            if (wr_exec) begin
                aw_got   <= 1'b0;
                w_got    <= 1'b0;
                bvalid_q <= 1'b1;
                bresp_q  <= RESP_OKAY;

                case (wr_addr_q)
                    ADDR_BEAT: begin
                        if (full_wr)
                            beat_q <= 20'(wdata_q);
                    end
                    ADDR_START: begin
                        if (full_wr)
                            start_q <= wdata_q[0];
                    end
                    ADDR_DONE: begin
                        // Writing LSB = 1 clears the done status
                        if (full_wr && wdata_q[0])
                            done_q <= 1'b0;
                    end
                    ADDR_WB: begin
                        if (full_wr)
                            wb_q <= wdata_q[0];
                    end
                    ADDR_ID: begin
                        // Read-only register
                        bresp_q <= RESP_SLVERR;
                    end
                    default: begin
                        bresp_q <= RESP_SLVERR;
                    end
                endcase
            end

            // Hardware done event sets the status (takes priority over clear)
            if (done_i)
                done_q <= 1'b1;

            // ---------------- Read address capture ----------------
            if (arvalid_i && arready_o) begin
                rd_pend   <= 1'b1;
                rd_addr_q <= araddr_i[11:0];
            end

            // ---------------- Read data generation ----------------
            if (rd_pend) begin
                rd_pend  <= 1'b0;
                rvalid_q <= 1'b1;
                rdata_q  <= rd_value;
                rresp_q  <= rd_resp;
            end

            // ---------------- Read response handshake ----------------
            if (rvalid_q && rready_i)
                rvalid_q <= 1'b0;
        end
    end

endmodule
