module load_store_unit (
    input  logic        clk,
    input  logic        rst_n,

    // Data-cache interface
    output logic        dmem_req_o,
    input  logic        dmem_gnt_i,
    output logic [31:0] dmem_req_addr_o,
    output logic        dmem_req_we_o,
    output logic [3:0]  dmem_req_be_o,
    output logic [31:0] dmem_req_wdata_o,
    input  logic        dmem_rvalid_i,
    input  logic [31:0] dmem_rsp_rdata_i,

    // Execute stage interface
    input  logic        ex_if_req_i,
    input  logic        ex_if_we_i,
    input  logic [1:0]  ex_if_type_i,
    input  logic [31:0] ex_if_wdata_i,
    input  logic [31:0] ex_if_addr_base_i,
    input  logic [31:0] ex_if_addr_offset_i,
    output logic        ex_if_ready_o,

    // Writeback interface
    output logic [31:0] wb_if_rdata_o,
    output logic        wb_if_rvalid_o
);

    // ------------------------------------------------------------------
    // Combinational address / byte-enable / alignment decode
    // ------------------------------------------------------------------
    logic [31:0] eff_addr;
    logic [3:0]  be_comb;
    logic [31:0] wdata_comb;
    logic        valid_access;

    assign eff_addr = ex_if_addr_base_i + ex_if_addr_offset_i;

    always_comb begin
        be_comb      = 4'b0000;
        wdata_comb   = 32'd0;
        valid_access = 1'b0;
        case (ex_if_type_i)
            2'b00: begin // byte
                valid_access = 1'b1;
                be_comb      = 4'b0001 << eff_addr[1:0];
                wdata_comb   = ex_if_wdata_i << (8 * eff_addr[1:0]);
            end
            2'b01: begin // halfword, must be 2-byte aligned
                valid_access = ~eff_addr[0];
                be_comb      = eff_addr[1] ? 4'b1100 : 4'b0011;
                wdata_comb   = eff_addr[1] ? {ex_if_wdata_i[15:0], 16'd0}
                                           : {16'd0, ex_if_wdata_i[15:0]};
            end
            2'b10: begin // word, must be 4-byte aligned
                valid_access = (eff_addr[1:0] == 2'b00);
                be_comb      = 4'b1111;
                wdata_comb   = ex_if_wdata_i;
            end
            default: begin
                valid_access = 1'b0;
                be_comb      = 4'b0000;
                wdata_comb   = 32'd0;
            end
        endcase
    end

    // ------------------------------------------------------------------
    // Sequential control
    // ------------------------------------------------------------------
    logic accept;
    logic ld_pend;   // a load has been issued and its response is pending

    assign accept = ex_if_req_i & ex_if_ready_o & valid_access;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            dmem_req_o        <= 1'b0;
            dmem_req_we_o     <= 1'b0;
            dmem_req_addr_o   <= 32'd0;
            dmem_req_be_o     <= 4'd0;
            dmem_req_wdata_o  <= 32'd0;
            ex_if_ready_o     <= 1'b1;
            wb_if_rdata_o     <= 32'd0;
            wb_if_rvalid_o    <= 1'b0;
            ld_pend           <= 1'b0;
        end else begin
            // Default: response valid is a one-cycle pulse
            wb_if_rvalid_o <= 1'b0;

            // Accept a new request from EX stage
            if (accept) begin
                dmem_req_o       <= 1'b1;
                dmem_req_we_o    <= ex_if_we_i;
                dmem_req_addr_o  <= eff_addr;
                dmem_req_be_o    <= be_comb;
                dmem_req_wdata_o <= ex_if_we_i ? wdata_comb : 32'd0;
                ex_if_ready_o    <= 1'b0;
                ld_pend          <= ~ex_if_we_i;
            end else if (dmem_req_o && dmem_gnt_i) begin
                // Request granted: drop request signals
                dmem_req_o       <= 1'b0;
                dmem_req_we_o    <= 1'b0;
                dmem_req_addr_o  <= 32'd0;
                dmem_req_be_o    <= 4'd0;
                dmem_req_wdata_o <= 32'd0;
                // Store completes on grant
                if (dmem_req_we_o) begin
                    ex_if_ready_o <= 1'b1;
                end
            end

            // Load response from memory
            if (ld_pend && dmem_rvalid_i) begin
                ld_pend        <= 1'b0;
                ex_if_ready_o  <= 1'b1;
                wb_if_rdata_o  <= dmem_rsp_rdata_i;
                wb_if_rvalid_o <= 1'b1;
            end
        end
    end

endmodule
