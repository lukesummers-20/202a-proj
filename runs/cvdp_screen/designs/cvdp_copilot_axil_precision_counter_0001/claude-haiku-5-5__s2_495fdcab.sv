// rtl/precision_counter_axi.sv
// AXI4-Lite slave wrapper around a configurable high-precision countdown counter.

module precision_counter_axi #(
    parameter integer C_S_AXI_DATA_WIDTH = 32,
    parameter integer C_S_AXI_ADDR_WIDTH = 8
) (
    // Clock and reset
    input  wire                              axi_aclk,
    input  wire                              axi_aresetn,

    // AXI4-Lite write address channel
    input  wire [C_S_AXI_ADDR_WIDTH-1:0]     axi_awaddr,
    input  wire                              axi_awvalid,
    output wire                              axi_awready,

    // AXI4-Lite write data channel
    input  wire [C_S_AXI_DATA_WIDTH-1:0]     axi_wdata,
    input  wire [(C_S_AXI_DATA_WIDTH/8)-1:0] axi_wstrb,
    input  wire                              axi_wvalid,
    output wire                              axi_wready,

    // AXI4-Lite write response channel
    output reg  [1:0]                        axi_bresp,
    output reg                               axi_bvalid,
    input  wire                              axi_bready,

    // AXI4-Lite read address channel
    input  wire [C_S_AXI_ADDR_WIDTH-1:0]     axi_araddr,
    input  wire                              axi_arvalid,
    output wire                              axi_arready,

    // AXI4-Lite read data channel
    output reg  [C_S_AXI_DATA_WIDTH-1:0]     axi_rdata,
    output reg  [1:0]                        axi_rresp,
    output reg                               axi_rvalid,
    input  wire                              axi_rready,

    // Control outputs
    output wire                              axi_ap_done,
    output wire                              irq
);

    localparam integer D    = C_S_AXI_DATA_WIDTH;
    localparam integer A    = C_S_AXI_ADDR_WIDTH;
    localparam integer STRB = D/8;

    // Register selection codes
    localparam [2:0] R_NONE   = 3'd0;
    localparam [2:0] R_CTL    = 3'd1;  // 0x00
    localparam [2:0] R_DONE   = 3'd2;  // 0x0C (read-only status)
    localparam [2:0] R_T      = 3'd3;  // 0x10
    localparam [2:0] R_V      = 3'd4;  // 0x20
    localparam [2:0] R_MASK   = 3'd5;  // 0x24
    localparam [2:0] R_THRESH = 3'd6;  // 0x28

    // Internal state
    reg             aw_pend;
    reg             w_pend;
    reg [A-1:0]     waddr_q;
    reg [D-1:0]     wdata_q;
    reg [STRB-1:0]  wstrb_q;

    reg             running;
    reg             done_q;
    reg [D-1:0]     reg_t;
    reg [D-1:0]     reg_v;
    reg [D-1:0]     reg_mask;
    reg [D-1:0]     reg_thresh;

    // Handshake readiness (no ready while a response is pending or a request is held)
    assign axi_awready = axi_aresetn & ~aw_pend & ~axi_bvalid;
    assign axi_wready  = axi_aresetn & ~w_pend  & ~axi_bvalid;
    assign axi_arready = axi_aresetn & ~axi_rvalid;

    // Status / interrupt outputs
    assign axi_ap_done = done_q;
    assign irq         = reg_mask[0] & running & (reg_v == reg_thresh);

    // Address decode: word-aligned, low two address bits ignored
    function automatic [2:0] dec(input [A-1:0] a);
        reg [A-3:0] w;
        begin
            w = a[A-1:2];
            case (w)
                'd0:  dec = R_CTL;
                'd3:  dec = R_DONE;
                'd4:  dec = R_T;
                'd8:  dec = R_V;
                'd9:  dec = R_MASK;
                'd10: dec = R_THRESH;
                default: dec = R_NONE;
            endcase
        end
    endfunction

    // Byte-strobe merge
    function automatic [D-1:0] merge(input [D-1:0] old_val,
                                     input [D-1:0] new_val,
                                     input [STRB-1:0] s);
        integer i;
        begin
            merge = old_val;
            for (i = 0; i < STRB; i = i + 1) begin
                if (s[i])
                    merge[i*8 +: 8] = new_val[i*8 +: 8];
            end
        end
    endfunction

    // Write path: capture AW and W independently, execute when both captured
    always @(posedge axi_aclk or negedge axi_aresetn) begin
        if (!axi_aresetn) begin
            aw_pend    <= 1'b0;
            w_pend     <= 1'b0;
            waddr_q    <= {A{1'b0}};
            wdata_q    <= {D{1'b0}};
            wstrb_q    <= {STRB{1'b0}};
            axi_bvalid <= 1'b0;
            axi_bresp  <= 2'b00;
            running    <= 1'b0;
            done_q     <= 1'b0;
            reg_t      <= {D{1'b0}};
            reg_v      <= {D{1'b0}};
            reg_mask   <= {D{1'b0}};
            reg_thresh <= {D{1'b0}};
        end else begin
            // Capture handshakes
            if (axi_awvalid && axi_awready) begin
                aw_pend <= 1'b1;
                waddr_q <= axi_awaddr;
            end
            if (axi_wvalid && axi_wready) begin
                w_pend  <= 1'b1;
                wdata_q <= axi_wdata;
                wstrb_q <= axi_wstrb;
            end

            // Write response handshake
            if (axi_bvalid && axi_bready)
                axi_bvalid <= 1'b0;

            // Countdown / elapsed-time engine (runs before writes so writes take priority)
            if (running) begin
                if (reg_v != {D{1'b0}}) begin
                    reg_v <= reg_v - 1'b1;
                end else begin
                    reg_t  <= reg_t + 1'b1;
                    done_q <= 1'b1;
                end
            end

            // Execute write once address and data are both held
            if (aw_pend && w_pend) begin
                aw_pend    <= 1'b0;
                w_pend     <= 1'b0;
                axi_bvalid <= 1'b1;

                case (dec(waddr_q))
                    R_CTL: begin
                        axi_bresp <= 2'b00;
                        if (wstrb_q[0]) begin
                            running <= wdata_q[0];
                            if (wdata_q[0])
                                done_q <= 1'b0;   // start clears completion status
                        end
                        reg_t <= {D{1'b0}};       // any write to ctl resets elapsed time
                    end
                    R_T: begin
                        axi_bresp <= 2'b00;
                        reg_t     <= merge(reg_t, wdata_q, wstrb_q);
                    end
                    R_V: begin
                        axi_bresp <= 2'b00;
                        reg_v     <= merge(reg_v, wdata_q, wstrb_q);
                    end
                    R_MASK: begin
                        axi_bresp <= 2'b00;
                        reg_mask  <= merge(reg_mask, wdata_q, wstrb_q);
                    end
                    R_THRESH: begin
                        axi_bresp  <= 2'b00;
                        reg_thresh <= merge(reg_thresh, wdata_q, wstrb_q);
                    end
                    default: begin
                        // Unmapped or read-only (R_NONE, R_DONE): ignored, SLVERR
                        axi_bresp <= 2'b10;
                    end
                endcase
            end
        end
    end

    // Read path: accept address, produce data and response, hold until RREADY
    always @(posedge axi_aclk or negedge axi_aresetn) begin
        if (!axi_aresetn) begin
            axi_rvalid <= 1'b0;
            axi_rdata  <= {D{1'b0}};
            axi_rresp  <= 2'b00;
        end else begin
            if (axi_arvalid && axi_arready) begin
                axi_rvalid <= 1'b1;
                case (dec(axi_araddr))
                    R_CTL: begin
                        axi_rdata <= {{(D-1){1'b0}}, running};
                        axi_rresp <= 2'b00;
                    end
                    R_DONE: begin
                        axi_rdata <= {{(D-1){1'b0}}, done_q};
                        axi_rresp <= 2'b00;
                    end
                    R_T: begin
                        axi_rdata <= reg_t;
                        axi_rresp <= 2'b00;
                    end
                    R_V: begin
                        axi_rdata <= reg_v;
                        axi_rresp <= 2'b00;
                    end
                    R_MASK: begin
                        axi_rdata <= reg_mask;
                        axi_rresp <= 2'b00;
                    end
                    R_THRESH: begin
                        axi_rdata <= reg_thresh;
                        axi_rresp <= 2'b00;
                    end
                    default: begin
                        axi_rdata <= {D{1'b0}};
                        axi_rresp <= 2'b10;
                    end
                endcase
            end else if (axi_rvalid && axi_rready) begin
                axi_rvalid <= 1'b0;
            end
        end
    end

endmodule
