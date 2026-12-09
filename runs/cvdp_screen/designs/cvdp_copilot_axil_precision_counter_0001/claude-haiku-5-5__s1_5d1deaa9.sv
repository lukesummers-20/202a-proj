// rtl/precision_counter_axi.sv
// AXI4-Lite slave managing a high-precision countdown counter with
// elapsed-time tracking and threshold-based interrupt generation.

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
    output wire                                   axi_awready,

    // AXI4-Lite write data channel
    input  wire [C_S_AXI_DATA_WIDTH-1:0]          axi_wdata,
    input  wire [(C_S_AXI_DATA_WIDTH/8)-1:0]      axi_wstrb,
    input  wire                                   axi_wvalid,
    output wire                                   axi_wready,

    // AXI4-Lite write response channel
    output reg  [1:0]                             axi_bresp,
    output reg                                    axi_bvalid,
    input  wire                                   axi_bready,

    // AXI4-Lite read address channel
    input  wire [C_S_AXI_ADDR_WIDTH-1:0]          axi_araddr,
    input  wire                                   axi_arvalid,
    output wire                                   axi_arready,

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
    // Register offsets
    // ------------------------------------------------------------------
    localparam [C_S_AXI_ADDR_WIDTH-1:0] ADDR_CTL    = 'h00; // control (start/stop)
    localparam [C_S_AXI_ADDR_WIDTH-1:0] ADDR_STAT   = 'h0C; // status (ap_done), read-only
    localparam [C_S_AXI_ADDR_WIDTH-1:0] ADDR_T      = 'h10; // elapsed time
    localparam [C_S_AXI_ADDR_WIDTH-1:0] ADDR_V      = 'h20; // countdown value
    localparam [C_S_AXI_ADDR_WIDTH-1:0] ADDR_MASK   = 'h24; // irq mask
    localparam [C_S_AXI_ADDR_WIDTH-1:0] ADDR_THRESH = 'h28; // irq threshold

    // ------------------------------------------------------------------
    // Internal state
    // ------------------------------------------------------------------
    reg                              run_r;
    reg [C_S_AXI_DATA_WIDTH-1:0]     t_r;
    reg [C_S_AXI_DATA_WIDTH-1:0]     v_r;
    reg [C_S_AXI_DATA_WIDTH-1:0]     mask_r;
    reg [C_S_AXI_DATA_WIDTH-1:0]     thresh_r;

    // Write path capture state
    reg                              aw_got;
    reg                              w_got;
    reg [C_S_AXI_ADDR_WIDTH-1:0]     wr_addr;
    reg [C_S_AXI_DATA_WIDTH-1:0]     wr_data;
    reg [(C_S_AXI_DATA_WIDTH/8)-1:0] wr_strb;

    // Handshake helpers
    wire aw_hs = axi_awvalid & axi_awready;
    wire w_hs  = axi_wvalid  & axi_wready;
    wire ar_hs = axi_arvalid & axi_arready;

    // Flow control: accept one address/data phase at a time, and do not
    // accept new requests while a write response is pending.
    assign axi_awready = ~aw_got & ~axi_bvalid;
    assign axi_wready  = ~w_got  & ~axi_bvalid;
    assign axi_arready = ~axi_rvalid;

    // Completion flag and interrupt
    wire done_w = (v_r == {C_S_AXI_DATA_WIDTH{1'b0}});
    assign axi_ap_done = done_w;
    assign irq = mask_r[0] & run_r & (v_r == thresh_r);

    // ------------------------------------------------------------------
    // Byte-strobe merge helper
    // ------------------------------------------------------------------
    function [C_S_AXI_DATA_WIDTH-1:0] merge_strb;
        input [C_S_AXI_DATA_WIDTH-1:0]     old_val;
        input [C_S_AXI_DATA_WIDTH-1:0]     new_val;
        input [(C_S_AXI_DATA_WIDTH/8)-1:0] strb;
        integer i;
        begin
            for (i = 0; i < C_S_AXI_DATA_WIDTH; i = i + 1) begin
                merge_strb[i] = strb[i/8] ? new_val[i] : old_val[i];
            end
        end
    endfunction

    // ------------------------------------------------------------------
    // Write address decode / error detection (for captured write)
    // ------------------------------------------------------------------
    reg wr_err;
    always @* begin
        case (wr_addr)
            ADDR_CTL, ADDR_T, ADDR_V, ADDR_MASK, ADDR_THRESH: wr_err = 1'b0;
            default:                                          wr_err = 1'b1; // includes read-only STAT
        endcase
    end

    // ------------------------------------------------------------------
    // Read data mux (sampled on AR handshake)
    // ------------------------------------------------------------------
    reg [C_S_AXI_DATA_WIDTH-1:0] rd_val;
    reg                          rd_err;
    always @* begin
        rd_val = {C_S_AXI_DATA_WIDTH{1'b0}};
        rd_err = 1'b0;
        case (axi_araddr)
            ADDR_CTL:    rd_val = {{(C_S_AXI_DATA_WIDTH-1){1'b0}}, run_r};
            ADDR_STAT:   rd_val = {{(C_S_AXI_DATA_WIDTH-1){1'b0}}, done_w};
            ADDR_T:      rd_val = t_r;
            ADDR_V:      rd_val = v_r;
            ADDR_MASK:   rd_val = mask_r;
            ADDR_THRESH: rd_val = thresh_r;
            default: begin
                rd_val = {C_S_AXI_DATA_WIDTH{1'b0}};
                rd_err = 1'b1;
            end
        endcase
    end

    // ------------------------------------------------------------------
    // Write path, counter, elapsed time, and state
    // ------------------------------------------------------------------
    always @(posedge axi_aclk or negedge axi_aresetn) begin
        if (!axi_aresetn) begin
            run_r     <= 1'b0;
            t_r       <= {C_S_AXI_DATA_WIDTH{1'b0}};
            v_r       <= {C_S_AXI_DATA_WIDTH{1'b0}};
            mask_r    <= {C_S_AXI_DATA_WIDTH{1'b0}};
            thresh_r  <= {C_S_AXI_DATA_WIDTH{1'b0}};
            aw_got    <= 1'b0;
            w_got     <= 1'b0;
            wr_addr   <= {C_S_AXI_ADDR_WIDTH{1'b0}};
            wr_data   <= {C_S_AXI_DATA_WIDTH{1'b0}};
            wr_strb   <= {(C_S_AXI_DATA_WIDTH/8){1'b0}};
            axi_bvalid <= 1'b0;
            axi_bresp <= 2'b00;
        end else begin
            // Capture address and data on handshake
            if (aw_hs) begin
                aw_got  <= 1'b1;
                wr_addr <= axi_awaddr;
            end
            if (w_hs) begin
                w_got   <= 1'b1;
                wr_data <= axi_wdata;
                wr_strb <= axi_wstrb;
            end

            // Countdown: decrement while running and non-zero
            if (run_r && (v_r != {C_S_AXI_DATA_WIDTH{1'b0}}))
                v_r <= v_r - 1'b1;

            // Elapsed time: increments while countdown value is zero
            if (v_r == {C_S_AXI_DATA_WIDTH{1'b0}})
                t_r <= t_r + 1'b1;

            // Write response acknowledged by master
            if (axi_bvalid && axi_bready)
                axi_bvalid <= 1'b0;

            // Commit write once both address and data have been captured.
            // Writes below override the counter updates above (last NBA wins).
            if (aw_got && w_got && !axi_bvalid) begin
                aw_got     <= 1'b0;
                w_got      <= 1'b0;
                axi_bvalid <= 1'b1;
                axi_bresp  <= wr_err ? 2'b10 : 2'b00;

                if (!wr_err) begin
                    case (wr_addr)
                        ADDR_CTL: begin
                            run_r <= wr_strb[0] ? wr_data[0] : run_r;
                            t_r   <= {C_S_AXI_DATA_WIDTH{1'b0}}; // writing CTL clears elapsed time
                        end
                        ADDR_T:      t_r      <= merge_strb(t_r,      wr_data, wr_strb);
                        ADDR_V:      v_r      <= merge_strb(v_r,      wr_data, wr_strb);
                        ADDR_MASK:   mask_r   <= merge_strb(mask_r,   wr_data, wr_strb);
                        ADDR_THRESH: thresh_r <= merge_strb(thresh_r, wr_data, wr_strb);
                        default: ;
                    endcase
                end
            end
        end
    end

    // ------------------------------------------------------------------
    // Read path
    // ------------------------------------------------------------------
    always @(posedge axi_aclk or negedge axi_aresetn) begin
        if (!axi_aresetn) begin
            axi_rvalid <= 1'b0;
            axi_rdata  <= {C_S_AXI_DATA_WIDTH{1'b0}};
            axi_rresp  <= 2'b00;
        end else begin
            if (ar_hs) begin
                axi_rvalid <= 1'b1;
                axi_rdata  <= rd_err ? {C_S_AXI_DATA_WIDTH{1'b0}} : rd_val;
                axi_rresp  <= rd_err ? 2'b10 : 2'b00;
            end else if (axi_rvalid && axi_rready) begin
                axi_rvalid <= 1'b0;
            end
        end
    end

endmodule
