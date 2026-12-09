// rtl/precision_counter_axi.sv
// AXI4-Lite slave wrapper for a high-precision countdown counter.
//
// Register map:
//   0x00  slv_reg_ctl        [0] start(1)/stop(0). Any write also clears slv_reg_t.
//   0x0C  ap_done status     [0] read-only, 1 when slv_reg_v == 0
//   0x10  slv_reg_t          elapsed cycles with slv_reg_v == 0 (R/W)
//   0x20  slv_reg_v          countdown value (R/W)
//   0x24  slv_reg_irq_mask   [0] interrupt enable (R/W)
//   0x28  slv_reg_irq_thresh interrupt threshold (R/W)
//
// Any other address yields SLVERR (2'b10) on both B and R channels.

module precision_counter_axi #(
    parameter integer C_S_AXI_DATA_WIDTH = 32,
    parameter integer C_S_AXI_ADDR_WIDTH = 8
)(
    input  logic                              axi_aclk,
    input  logic                              axi_aresetn,

    // Write address channel
    input  logic [C_S_AXI_ADDR_WIDTH-1:0]     axi_awaddr,
    input  logic                              axi_awvalid,
    output logic                              axi_awready,

    // Write data channel
    input  logic [C_S_AXI_DATA_WIDTH-1:0]     axi_wdata,
    input  logic [(C_S_AXI_DATA_WIDTH/8)-1:0] axi_wstrb,
    input  logic                              axi_wvalid,
    output logic                              axi_wready,

    // Write response channel
    output logic [1:0]                        axi_bresp,
    output logic                              axi_bvalid,
    input  logic                              axi_bready,

    // Read address channel
    input  logic [C_S_AXI_ADDR_WIDTH-1:0]     axi_araddr,
    input  logic                              axi_arvalid,
    output logic                              axi_arready,

    // Read data channel
    output logic [C_S_AXI_DATA_WIDTH-1:0]     axi_rdata,
    output logic [1:0]                        axi_rresp,
    output logic                              axi_rvalid,
    input  logic                              axi_rready,

    // Control outputs
    output logic                              axi_ap_done,
    output logic                              irq
);

    localparam integer STRB_WIDTH = C_S_AXI_DATA_WIDTH / 8;

    localparam logic [C_S_AXI_ADDR_WIDTH-1:0] ADDR_CTL        = 'h00;
    localparam logic [C_S_AXI_ADDR_WIDTH-1:0] ADDR_DONE       = 'h0C;
    localparam logic [C_S_AXI_ADDR_WIDTH-1:0] ADDR_T          = 'h10;
    localparam logic [C_S_AXI_ADDR_WIDTH-1:0] ADDR_V          = 'h20;
    localparam logic [C_S_AXI_ADDR_WIDTH-1:0] ADDR_IRQ_MASK   = 'h24;
    localparam logic [C_S_AXI_ADDR_WIDTH-1:0] ADDR_IRQ_THRESH = 'h28;

    localparam logic [1:0] RESP_OKAY   = 2'b00;
    localparam logic [1:0] RESP_SLVERR = 2'b10;

    // Internal state
    logic                          running;      // slv_reg_ctl[0]
    logic [C_S_AXI_DATA_WIDTH-1:0] reg_t;        // elapsed time
    logic [C_S_AXI_DATA_WIDTH-1:0] reg_v;        // countdown value
    logic [C_S_AXI_DATA_WIDTH-1:0] reg_irq_mask;
    logic [C_S_AXI_DATA_WIDTH-1:0] reg_irq_thresh;

    logic                          done_w;

    // Handshake control
    logic wr_fire;
    logic rd_fire;

    assign wr_fire = axi_awvalid && axi_wvalid && !axi_bvalid;
    assign rd_fire = axi_arvalid && !axi_rvalid;

    assign axi_awready = wr_fire;
    assign axi_wready  = wr_fire;
    assign axi_arready = rd_fire;

    assign done_w      = (reg_v == {C_S_AXI_DATA_WIDTH{1'b0}});
    assign axi_ap_done = done_w;

    assign irq = reg_irq_mask[0] && running && (reg_v == reg_irq_thresh);

    // Byte-lane merge helper for writes
    function automatic logic [C_S_AXI_DATA_WIDTH-1:0] merge_wdata(
        input logic [C_S_AXI_DATA_WIDTH-1:0] old_val,
        input logic [C_S_AXI_DATA_WIDTH-1:0] new_val,
        input logic [STRB_WIDTH-1:0]         strb
    );
        integer i;
        logic [C_S_AXI_DATA_WIDTH-1:0] result;
        begin
            result = old_val;
            for (i = 0; i < STRB_WIDTH; i = i + 1) begin
                if (strb[i])
                    result[i*8 +: 8] = new_val[i*8 +: 8];
            end
            merge_wdata = result;
        end
    endfunction

    // Write decode
    logic wr_ctl, wr_t, wr_v, wr_irq_mask, wr_irq_thresh, wr_addr_ok;

    always_comb begin
        wr_ctl        = wr_fire && (axi_awaddr == ADDR_CTL);
        wr_t          = wr_fire && (axi_awaddr == ADDR_T);
        wr_v          = wr_fire && (axi_awaddr == ADDR_V);
        wr_irq_mask   = wr_fire && (axi_awaddr == ADDR_IRQ_MASK);
        wr_irq_thresh = wr_fire && (axi_awaddr == ADDR_IRQ_THRESH);
        wr_addr_ok    = wr_ctl | wr_t | wr_v | wr_irq_mask | wr_irq_thresh;
    end

    // Write path: registers and B channel
    always_ff @(posedge axi_aclk or negedge axi_aresetn) begin
        if (!axi_aresetn) begin
            running         <= 1'b0;
            reg_t           <= '0;
            reg_v           <= '0;
            reg_irq_mask    <= '0;
            reg_irq_thresh  <= '0;
            axi_bvalid      <= 1'b0;
            axi_bresp       <= RESP_OKAY;
        end else begin
            // Control register: bit 0 start/stop, any write clears elapsed time
            if (wr_ctl) begin
                if (axi_wstrb[0])
                    running <= axi_wdata[0];
                reg_t <= '0;
            end

            // Elapsed time: software write has priority, otherwise count when done
            if (wr_t) begin
                reg_t <= merge_wdata(reg_t, axi_wdata, axi_wstrb);
            end else if (!wr_ctl && done_w) begin
                reg_t <= reg_t + 1'b1;
            end

            // Countdown value: software write has priority, otherwise decrement while running
            if (wr_v) begin
                reg_v <= merge_wdata(reg_v, axi_wdata, axi_wstrb);
            end else if (running && !done_w) begin
                reg_v <= reg_v - 1'b1;
            end

            if (wr_irq_mask)
                reg_irq_mask <= merge_wdata(reg_irq_mask, axi_wdata, axi_wstrb);

            if (wr_irq_thresh)
                reg_irq_thresh <= merge_wdata(reg_irq_thresh, axi_wdata, axi_wstrb);

            // Write response
            if (wr_fire) begin
                axi_bvalid <= 1'b1;
                axi_bresp  <= wr_addr_ok ? RESP_OKAY : RESP_SLVERR;
            end else if (axi_bvalid && axi_bready) begin
                axi_bvalid <= 1'b0;
            end
        end
    end

    // Read path: decode and R channel
    logic [C_S_AXI_DATA_WIDTH-1:0] read_mux;
    logic                          rd_addr_ok;

    always_comb begin
        read_mux   = '0;
        rd_addr_ok = 1'b1;
        case (axi_araddr)
            ADDR_CTL:        read_mux = {{(C_S_AXI_DATA_WIDTH-1){1'b0}}, running};
            ADDR_DONE:       read_mux = {{(C_S_AXI_DATA_WIDTH-1){1'b0}}, done_w};
            ADDR_T:          read_mux = reg_t;
            ADDR_V:          read_mux = reg_v;
            ADDR_IRQ_MASK:   read_mux = reg_irq_mask;
            ADDR_IRQ_THRESH: read_mux = reg_irq_thresh;
            default: begin
                read_mux   = '0;
                rd_addr_ok = 1'b0;
            end
        endcase
    end

    always_ff @(posedge axi_aclk or negedge axi_aresetn) begin
        if (!axi_aresetn) begin
            axi_rvalid <= 1'b0;
            axi_rdata  <= '0;
            axi_rresp  <= RESP_OKAY;
        end else begin
            if (rd_fire) begin
                axi_rvalid <= 1'b1;
                axi_rdata  <= read_mux;
                axi_rresp  <= rd_addr_ok ? RESP_OKAY : RESP_SLVERR;
            end else if (axi_rvalid && axi_rready) begin
                axi_rvalid <= 1'b0;
            end
        end
    end

endmodule
