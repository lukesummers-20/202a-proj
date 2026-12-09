// rtl/precision_counter_axi.sv
// AXI4-Lite slave wrapping a configurable high-precision countdown counter.
//
// Register map:
//   0x00  slv_reg_ctl        [0] run (1 = counting, 0 = stopped). Any write resets slv_reg_t.
//   0x0C  status (RO)        [0] ap_done
//   0x10  slv_reg_t          elapsed cycles while slv_reg_v == 0 (R/W)
//   0x20  slv_reg_v          countdown value (R/W)
//   0x24  slv_reg_irq_mask   [0] interrupt enable (R/W)
//   0x28  slv_reg_irq_thresh interrupt threshold (R/W)

module precision_counter_axi #(
    parameter integer C_S_AXI_DATA_WIDTH = 32,
    parameter integer C_S_AXI_ADDR_WIDTH = 8
)(
    // Clock and reset
    input  wire                                 axi_aclk,
    input  wire                                 axi_aresetn,

    // AXI4-Lite write address channel
    input  wire [C_S_AXI_ADDR_WIDTH-1:0]        axi_awaddr,
    input  wire                                 axi_awvalid,
    output reg                                  axi_awready,

    // AXI4-Lite write data channel
    input  wire [C_S_AXI_DATA_WIDTH-1:0]        axi_wdata,
    input  wire [(C_S_AXI_DATA_WIDTH/8)-1:0]    axi_wstrb,
    input  wire                                 axi_wvalid,
    output reg                                  axi_wready,

    // AXI4-Lite write response channel
    output reg [1:0]                            axi_bresp,
    output reg                                  axi_bvalid,
    input  wire                                 axi_bready,

    // AXI4-Lite read address channel
    input  wire [C_S_AXI_ADDR_WIDTH-1:0]        axi_araddr,
    input  wire                                 axi_arvalid,
    output reg                                  axi_arready,

    // AXI4-Lite read data channel
    output reg [C_S_AXI_DATA_WIDTH-1:0]         axi_rdata,
    output reg [1:0]                            axi_rresp,
    output reg                                  axi_rvalid,
    input  wire                                 axi_rready,

    // Control outputs
    output wire                                 axi_ap_done,
    output wire                                 irq
);

    // ------------------------------------------------------------------
    // Address map
    // ------------------------------------------------------------------
    localparam [C_S_AXI_ADDR_WIDTH-1:0] ADDR_CTL        = 'h00;
    localparam [C_S_AXI_ADDR_WIDTH-1:0] ADDR_STAT       = 'h0C;
    localparam [C_S_AXI_ADDR_WIDTH-1:0] ADDR_T          = 'h10;
    localparam [C_S_AXI_ADDR_WIDTH-1:0] ADDR_V          = 'h20;
    localparam [C_S_AXI_ADDR_WIDTH-1:0] ADDR_IRQ_MASK   = 'h24;
    localparam [C_S_AXI_ADDR_WIDTH-1:0] ADDR_IRQ_THRESH = 'h28;

    localparam integer DW = C_S_AXI_DATA_WIDTH;
    localparam integer SW = C_S_AXI_DATA_WIDTH/8;

    // ------------------------------------------------------------------
    // Internal state
    // ------------------------------------------------------------------
    reg                  run_reg;
    reg [DW-1:0]         t_reg;
    reg [DW-1:0]         v_reg;
    reg [DW-1:0]         irq_mask_reg;
    reg [DW-1:0]         irq_thresh_reg;

    // Write capture registers
    reg                  aw_got;
    reg                  w_got;
    reg [C_S_AXI_ADDR_WIDTH-1:0] awaddr_l;
    reg [DW-1:0]         wdata_l;
    reg [SW-1:0]         wstrb_l;

    // ------------------------------------------------------------------
    // Helper functions
    // ------------------------------------------------------------------
    function automatic [DW-1:0] merge_word(input [DW-1:0] old_w,
                                           input [DW-1:0] new_w,
                                           input [SW-1:0] strb);
        integer i;
        begin
            merge_word = old_w;
            for (i = 0; i < SW; i = i + 1) begin
                if (strb[i])
                    merge_word[i*8 +: 8] = new_w[i*8 +: 8];
            end
        end
    endfunction

    function automatic addr_valid(input [C_S_AXI_ADDR_WIDTH-1:0] a);
        begin
            addr_valid = (a[1:0] == 2'b00) &&
                         ((a == ADDR_CTL)        ||
                          (a == ADDR_STAT)       ||
                          (a == ADDR_T)          ||
                          (a == ADDR_V)          ||
                          (a == ADDR_IRQ_MASK)   ||
                          (a == ADDR_IRQ_THRESH));
        end
    endfunction

    // ------------------------------------------------------------------
    // Status / outputs
    // ------------------------------------------------------------------
    wire ap_done_w = (v_reg == {DW{1'b0}});
    assign axi_ap_done = ap_done_w;
    assign irq = irq_mask_reg[0] && run_reg && (v_reg == irq_thresh_reg);

    // ------------------------------------------------------------------
    // Write channel handshake
    // ------------------------------------------------------------------
    wire wr_go  = aw_got && w_got && !axi_bvalid;
    wire wr_err = !addr_valid(awaddr_l);

    always @(posedge axi_aclk or negedge axi_aresetn) begin
        if (!axi_aresetn) begin
            axi_awready <= 1'b0;
            axi_wready  <= 1'b0;
            aw_got      <= 1'b0;
            w_got       <= 1'b0;
            awaddr_l    <= {C_S_AXI_ADDR_WIDTH{1'b0}};
            wdata_l     <= {DW{1'b0}};
            wstrb_l     <= {SW{1'b0}};
            axi_bvalid  <= 1'b0;
            axi_bresp   <= 2'b00;
        end else begin
            // Address channel: single-cycle ready pulse while a request is pending
            if (!axi_awready && axi_awvalid && !aw_got && !axi_bvalid)
                axi_awready <= 1'b1;
            else
                axi_awready <= 1'b0;

            // Data channel: single-cycle ready pulse while a request is pending
            if (!axi_wready && axi_wvalid && !w_got && !axi_bvalid)
                axi_wready <= 1'b1;
            else
                axi_wready <= 1'b0;

            // Capture accepted address
            if (axi_awvalid && axi_awready) begin
                aw_got   <= 1'b1;
                awaddr_l <= axi_awaddr;
            end

            // Capture accepted data
            if (axi_wvalid && axi_wready) begin
                w_got   <= 1'b1;
                wdata_l <= axi_wdata;
                wstrb_l <= axi_wstrb;
            end

            // Both halves received: complete the write and respond
            if (wr_go) begin
                aw_got <= 1'b0;
                w_got  <= 1'b0;
            end

            if (wr_go) begin
                axi_bvalid <= 1'b1;
                axi_bresp  <= wr_err ? 2'b10 : 2'b00;
            end else if (axi_bvalid && axi_bready) begin
                axi_bvalid <= 1'b0;
            end
        end
    end

    // ------------------------------------------------------------------
    // Register file and counter logic
    // ------------------------------------------------------------------
    always @(posedge axi_aclk or negedge axi_aresetn) begin
        if (!axi_aresetn) begin
            run_reg        <= 1'b0;
            t_reg          <= {DW{1'b0}};
            v_reg          <= {DW{1'b0}};
            irq_mask_reg   <= {DW{1'b0}};
            irq_thresh_reg <= {DW{1'b0}};
        end else begin
            // Free-running behaviour (may be overridden by a register write below)
            if (run_reg && (v_reg != {DW{1'b0}}))
                v_reg <= v_reg - {{(DW-1){1'b0}}, 1'b1};

            if (ap_done_w)
                t_reg <= t_reg + {{(DW-1){1'b0}}, 1'b1};

            // Register writes (take priority over the background updates above)
            if (wr_go && !wr_err) begin
                case (awaddr_l)
                    ADDR_CTL: begin
                        run_reg <= merge_word({{(DW-1){1'b0}}, run_reg}, wdata_l, wstrb_l)
                                   [0];
                        t_reg   <= {DW{1'b0}};   // writing CTL resets elapsed time
                    end
                    ADDR_T: begin
                        t_reg <= merge_word(t_reg, wdata_l, wstrb_l);
                    end
                    ADDR_V: begin
                        v_reg <= merge_word(v_reg, wdata_l, wstrb_l);
                    end
                    ADDR_IRQ_MASK: begin
                        irq_mask_reg <= merge_word(irq_mask_reg, wdata_l, wstrb_l);
                    end
                    ADDR_IRQ_THRESH: begin
                        irq_thresh_reg <= merge_word(irq_thresh_reg, wdata_l, wstrb_l);
                    end
                    default: begin
                        // Unsupported address: ignored
                    end
                endcase
            end
        end
    end

    // ------------------------------------------------------------------
    // Read channel handshake
    // ------------------------------------------------------------------
    reg [DW-1:0] rd_data_mux;
    always @(*) begin
        case (axi_araddr)
            ADDR_CTL:        rd_data_mux = {{(DW-1){1'b0}}, run_reg};
            ADDR_STAT:       rd_data_mux = {{(DW-1){1'b0}}, ap_done_w};
            ADDR_T:          rd_data_mux = t_reg;
            ADDR_V:          rd_data_mux = v_reg;
            ADDR_IRQ_MASK:   rd_data_mux = irq_mask_reg;
            ADDR_IRQ_THRESH: rd_data_mux = irq_thresh_reg;
            default:         rd_data_mux = {DW{1'b0}};
        endcase
    end

    always @(posedge axi_aclk or negedge axi_aresetn) begin
        if (!axi_aresetn) begin
            axi_arready <= 1'b0;
            axi_rvalid  <= 1'b0;
            axi_rdata   <= {DW{1'b0}};
            axi_rresp   <= 2'b00;
        end else begin
            // Address ready pulse while a request is pending
            if (!axi_arready && axi_arvalid && !axi_rvalid)
                axi_arready <= 1'b1;
            else
                axi_arready <= 1'b0;

            // Address handshake: latch data and response
            if (axi_arvalid && axi_arready) begin
                axi_rvalid <= 1'b1;
                axi_rresp  <= addr_valid(axi_araddr) ? 2'b00 : 2'b10;
                axi_rdata  <= addr_valid(axi_araddr) ? rd_data_mux : {DW{1'b0}};
            end else if (axi_rvalid && axi_rready) begin
                axi_rvalid <= 1'b0;
            end
        end
    end

endmodule
