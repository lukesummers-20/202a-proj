module load_store_unit (
    // Clock and reset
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

    // Execution stage interface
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

    // Combinational address calculation
    logic [31:0] eff_addr;
    logic [1:0]  lsb;
    logic [3:0]  be_c;
    logic [31:0] wdata_c;
    logic        valid_c;
    logic [4:0]  shamt;

    assign eff_addr = ex_if_addr_base_i + ex_if_addr_offset_i;
    assign lsb      = eff_addr[1:0];
    assign shamt    = {lsb, 3'b000};

    // Byte enable, write-data lane placement and access validity
    always_comb begin
        be_c    = 4'b0000;
        wdata_c = 32'b0;
        valid_c = 1'b1;
        case (ex_if_type_i)
            2'b00: begin // byte
                be_c    = 4'b0001 << lsb;
                wdata_c = ex_if_wdata_i << shamt;
            end
            2'b01: begin // halfword, must be 2-byte aligned
                if (!lsb[0]) begin
                    if (lsb[1]) begin
                        be_c    = 4'b1100;
                        wdata_c = {ex_if_wdata_i[15:0], 16'b0};
                    end else begin
                        be_c    = 4'b0011;
                        wdata_c = {16'b0, ex_if_wdata_i[15:0]};
                    end
                end else begin
                    valid_c = 1'b0;
                end
            end
            2'b10: begin // word, must be 4-byte aligned
                if (lsb == 2'b00) begin
                    be_c    = 4'b1111;
                    wdata_c = ex_if_wdata_i;
                end else begin
                    valid_c = 1'b0;
                end
            end
            default: begin
                valid_c = 1'b0;
            end
        endcase
    end

    // Accept condition
    logic accept;
    assign accept = ex_if_req_i && ex_if_ready_o && valid_c;

    // Internal state
    logic rd_pending;   // granted load, waiting for read data
    logic load_gnt_now;
    logic wb_valid_c;

    assign load_gnt_now = dmem_req_o && dmem_gnt_i && !dmem_req_we_o;
    assign wb_valid_c   = dmem_rvalid_i && (rd_pending || load_gnt_now);

    // Sequential logic
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            dmem_req_o       <= 1'b0;
            dmem_req_we_o    <= 1'b0;
            dmem_req_addr_o  <= 32'b0;
            dmem_req_be_o    <= 4'b0;
            dmem_req_wdata_o <= 32'b0;
            ex_if_ready_o    <= 1'b1;
            rd_pending       <= 1'b0;
            wb_if_rdata_o    <= 32'b0;
            wb_if_rvalid_o   <= 1'b0;
        end else begin
            // Default: response valid is a single-cycle pulse
            wb_if_rvalid_o <= 1'b0;

            if (accept) begin
                // Issue new transaction to data cache
                dmem_req_o       <= 1'b1;
                dmem_req_we_o    <= ex_if_we_i;
                dmem_req_addr_o  <= eff_addr;
                dmem_req_be_o    <= be_c;
                dmem_req_wdata_o <= ex_if_we_i ? wdata_c : 32'b0;
                ex_if_ready_o    <= 1'b0;
            end else if (dmem_req_o && dmem_gnt_i) begin
                // Request granted: drop request signals
                dmem_req_o       <= 1'b0;
                dmem_req_we_o    <= 1'b0;
                dmem_req_addr_o  <= 32'b0;
                dmem_req_be_o    <= 4'b0;
                dmem_req_wdata_o <= 32'b0;

                if (dmem_req_we_o) begin
                    // Store completes on grant
                    ex_if_ready_o <= 1'b1;
                end else if (dmem_rvalid_i) begin
                    // Load response arrived in the same cycle as grant
                    rd_pending    <= 1'b0;
                    ex_if_ready_o <= 1'b1;
                end else begin
                    // Load waiting for response
                    rd_pending    <= 1'b1;
                end
            end

            // Load response handling (for loads already pending)
            if (rd_pending && dmem_rvalid_i) begin
                rd_pending    <= 1'b0;
                ex_if_ready_o <= 1'b1;
            end

            // Writeback response
            if (wb_valid_c) begin
                wb_if_rdata_o  <= dmem_rsp_rdata_i;
                wb_if_rvalid_o <= 1'b1;
            end
        end
    end

endmodule
