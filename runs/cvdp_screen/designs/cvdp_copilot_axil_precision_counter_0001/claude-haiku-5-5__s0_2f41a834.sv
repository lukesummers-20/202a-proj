module precision_counter_axi #(
    parameter integer C_S_AXI_DATA_WIDTH = 32,
    parameter integer C_S_AXI_ADDR_WIDTH = 8
)(
    // Clock and reset
    input  wire                                   axi_aclk,
    input  wire                                   axi_aresetn,

    // AXI4-Lite write address channel
    input  wire [C_S_AXI_ADDR_WIDTH-1:0]          axi_awaddr,
    input  wire                                   axi_awvalid,
    output reg                                    axi_awready,

    // AXI4-Lite write data channel
    input  wire [C_S_AXI_DATA_WIDTH-1:0]          axi_wdata,
    input  wire [(C_S_AXI_DATA_WIDTH/8)-1:0]      axi_wstrb,
    input  wire                                   axi_wvalid,
    output reg                                    axi_wready,

    // AXI4-Lite write response channel
    output reg  [1:0]                             axi_bresp,
    output reg                                    axi_bvalid,
    input  wire                                   axi_bready,

    // AXI4-Lite read address channel
    input  wire [C_S_AXI_ADDR_WIDTH-1:0]          axi_araddr,
    input  wire                                   axi_arvalid,
    output reg                                    axi_arready,

    // AXI4-Lite read data channel
    output reg  [C_S_AXI_DATA_WIDTH-1:0]          axi_rdata,
    output reg  [1:0]                             axi_rresp,
    output reg                                    axi_rvalid,
    input  wire                                   axi_rready,

    // Control outputs
    output wire                                   axi_ap_done,
    output wire                                   irq
);

    // ------------------------------------------------------------------
    // Register address map
    // ------------------------------------------------------------------
    localparam [C_S_AXI_ADDR_WIDTH-1:0] ADDR_CTL        = 8'h00;
    localparam [C_S_AXI_ADDR_WIDTH-1:0] ADDR_STAT       = 8'h0C;
    localparam [C_S_AXI_ADDR_WIDTH-1:0] ADDR_T          = 8'h10;
    localparam [C_S_AXI_ADDR_WIDTH-1:0] ADDR_V          = 8'h20;
    localparam [C_S_AXI_ADDR_WIDTH-1:0] ADDR_IRQ_MASK   = 8'h24;
    localparam [C_S_AXI_ADDR_WIDTH-1:0] ADDR_IRQ_THRESH = 8'h28;

    // ------------------------------------------------------------------
    // Internal registers
    // ------------------------------------------------------------------
    reg                                 reg_run;     // slv_reg_ctl[0]
    reg [C_S_AXI_DATA_WIDTH-1:0]        reg_t;       // slv_reg_t
    reg [C_S_AXI_DATA_WIDTH-1:0]        reg_v;       // slv_reg_v
    reg [C_S_AXI_DATA_WIDTH-1:0]        reg_irq_mask;
    reg [C_S_AXI_DATA_WIDTH-1:0]        reg_irq_thresh;

    // ------------------------------------------------------------------
    // Address decode
    // ------------------------------------------------------------------
    wire wr_addr_ok = (axi_awaddr == ADDR_CTL)        ||
                      (axi_awaddr == ADDR_STAT)       ||
                      (axi_awaddr == ADDR_T)          ||
                      (axi_awaddr == ADDR_V)          ||
                      (axi_awaddr == ADDR_IRQ_MASK)   ||
                      (axi_awaddr == ADDR_IRQ_THRESH);

    wire rd_addr_ok = (axi_araddr == ADDR_CTL)        ||
                      (axi_araddr == ADDR_STAT)       ||
                      (axi_araddr == ADDR_T)          ||
                      (axi_araddr == ADDR_V)          ||
                      (axi_araddr == ADDR_IRQ_MASK)   ||
                      (axi_araddr == ADDR_IRQ_THRESH);

    // Status / done flag
    wire done_flag = (reg_v == {C_S_AXI_DATA_WIDTH{1'b0}});

    // ------------------------------------------------------------------
    // Output assignments
    // ------------------------------------------------------------------
    assign axi_ap_done = done_flag;
    assign irq = reg_irq_mask[0] && reg_run && (reg_v == reg_irq_thresh);

    // ------------------------------------------------------------------
    // Byte-strobe merge helper
    // ------------------------------------------------------------------
    function [C_S_AXI_DATA_WIDTH-1:0] merge_strb;
        input [C_S_AXI_DATA_WIDTH-1:0]     old_val;
        input [C_S_AXI_DATA_WIDTH-1:0]     new_val;
        input [(C_S_AXI_DATA_WIDTH/8)-1:0] strb;
        integer i;
        begin
            merge_strb = old_val;
            for (i = 0; i < C_S_AXI_DATA_WIDTH/8; i = i + 1) begin
                if (strb[i])
                    merge_strb[8*i +: 8] = new_val[8*i +: 8];
            end
        end
    endfunction

    // Read data mux
    function [C_S_AXI_DATA_WIDTH-1:0] read_mux;
        input [C_S_AXI_ADDR_WIDTH-1:0] addr;
        begin
            case (addr)
                ADDR_CTL:        read_mux = {{(C_S_AXI_DATA_WIDTH-1){1'b0}}, reg_run};
                ADDR_STAT:       read_mux = {{(C_S_AXI_DATA_WIDTH-1){1'b0}}, done_flag};
                ADDR_T:          read_mux = reg_t;
                ADDR_V:          read_mux = reg_v;
                ADDR_IRQ_MASK:   read_mux = reg_irq_mask;
                ADDR_IRQ_THRESH: read_mux = reg_irq_thresh;
                default:         read_mux = {C_S_AXI_DATA_WIDTH{1'b0}};
            endcase
        end
    endfunction

    // ------------------------------------------------------------------
    // Write fire: both address and data accepted in the same cycle
    // ------------------------------------------------------------------
    wire wr_fire = axi_awready && axi_wready;

    // ------------------------------------------------------------------
    // Main sequential logic
    // ------------------------------------------------------------------
    always @(posedge axi_aclk or negedge axi_aresetn) begin
        if (!axi_aresetn) begin
            axi_awready     <= 1'b0;
            axi_wready      <= 1'b0;
            axi_bresp       <= 2'b00;
            axi_bvalid      <= 1'b0;
            axi_arready     <= 1'b0;
            axi_rdata       <= {C_S_AXI_DATA_WIDTH{1'b0}};
            axi_rresp       <= 2'b00;
            axi_rvalid      <= 1'b0;
            reg_run         <= 1'b0;
            reg_t           <= {C_S_AXI_DATA_WIDTH{1'b0}};
            reg_v           <= {C_S_AXI_DATA_WIDTH{1'b0}};
            reg_irq_mask    <= {C_S_AXI_DATA_WIDTH{1'b0}};
            reg_irq_thresh  <= {C_S_AXI_DATA_WIDTH{1'b0}};
        end else begin

            // ----------------------------------------------------------
            // Countdown and elapsed-time behaviour (default actions;
            // register writes below override these when they occur)
            // ----------------------------------------------------------
            if (reg_run && !done_flag)
                reg_v <= reg_v - 1'b1;

            if (done_flag)
                reg_t <= reg_t + 1'b1;

            // ----------------------------------------------------------
            // Write channel
            // ----------------------------------------------------------
            if (axi_bvalid && axi_bready)
                axi_bvalid <= 1'b0;

            if (!axi_awready && !axi_bvalid && axi_awvalid && axi_wvalid) begin
                // Accept address and data together (one-cycle ready pulse)
                axi_awready <= 1'b1;
                axi_wready  <= 1'b1;
            end else if (wr_fire) begin
                axi_awready <= 1'b0;
                axi_wready  <= 1'b0;
                axi_bvalid  <= 1'b1;
                axi_bresp   <= wr_addr_ok ? 2'b00 : 2'b10;

                if (wr_addr_ok) begin
                    case (axi_awaddr)
                        ADDR_CTL: begin
                            if (axi_wstrb[0])
                                reg_run <= axi_wdata[0];
                            reg_t <= {C_S_AXI_DATA_WIDTH{1'b0}};   // writing CTL resets elapsed time
                        end
                        ADDR_STAT: begin
                            // Read-only status: write ignored
                        end
                        ADDR_T: begin
                            reg_t <= merge_strb(reg_t, axi_wdata, axi_wstrb);
                        end
                        ADDR_V: begin
                            reg_v <= merge_strb(reg_v, axi_wdata, axi_wstrb);
                        end
                        ADDR_IRQ_MASK: begin
                            reg_irq_mask <= merge_strb(reg_irq_mask, axi_wdata, axi_wstrb);
                        end
                        ADDR_IRQ_THRESH: begin
                            reg_irq_thresh <= merge_strb(reg_irq_thresh, axi_wdata, axi_wstrb);
                        end
                        default: begin
                            // Not reachable: address already checked
                        end
                    endcase
                end
                // Invalid addresses: registers unchanged, SLVERR returned
            end

            // ----------------------------------------------------------
            // Read channel
            // ----------------------------------------------------------
            if (axi_rvalid && axi_rready)
                axi_rvalid <= 1'b0;

            if (axi_arready && axi_arvalid) begin
                // Address handshake completes on this edge
                axi_arready <= 1'b0;
                axi_rvalid  <= 1'b1;
                axi_rdata   <= rd_addr_ok ? read_mux(axi_araddr) : {C_S_AXI_DATA_WIDTH{1'b0}};
                axi_rresp   <= rd_addr_ok ? 2'b00 : 2'b10;
            end else if (!axi_arready && !axi_rvalid && axi_arvalid) begin
                // Assert ready for one cycle to accept the address
                axi_arready <= 1'b1;
            end
        end
    end

endmodule
