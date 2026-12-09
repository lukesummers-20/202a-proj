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

    // Data type encodings
    localparam logic [1:0] TYPE_BYTE = 2'b00;
    localparam logic [1:0] TYPE_HALF = 2'b01;
    localparam logic [1:0] TYPE_WORD = 2'b10;

    // Combinational address calculation
    logic [31:0] ex_addr;
    assign ex_addr = ex_if_addr_base_i + ex_if_addr_offset_i;

    // Alignment / type validity check
    logic aligned_ok;
    logic type_valid;
    logic req_ok;

    always_comb begin
        type_valid = 1'b1;
        aligned_ok = 1'b1;
        case (ex_if_type_i)
            TYPE_BYTE: aligned_ok = 1'b1;
            TYPE_HALF: aligned_ok = ~ex_addr[0];
            TYPE_WORD: aligned_ok = (ex_addr[1:0] == 2'b00);
            default: begin
                type_valid = 1'b0;
                aligned_ok = 1'b0;
            end
        endcase
    end

    assign req_ok = ex_if_req_i & ex_if_ready_o & type_valid & aligned_ok;

    // Byte enable generation (combinational, based on effective address)
    logic [3:0] be_calc;
    always_comb begin
        case (ex_if_type_i)
            TYPE_BYTE: be_calc = 4'b0001 << ex_addr[1:0];
            TYPE_HALF: be_calc = ex_addr[1] ? 4'b1100 : 4'b0011;
            TYPE_WORD: be_calc = 4'b1111;
            default:   be_calc = 4'b0000;
        endcase
    end

    // Write data replicated across byte lanes; byte enables select the lane
    logic [31:0] wdata_calc;
    always_comb begin
        case (ex_if_type_i)
            TYPE_BYTE: wdata_calc = {4{ex_if_wdata_i[7:0]}};
            TYPE_HALF: wdata_calc = {2{ex_if_wdata_i[15:0]}};
            default:   wdata_calc = ex_if_wdata_i;
        endcase
    end

    // Outstanding-load tracking
    logic load_pending;

    // Sequential logic
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            ex_if_ready_o     <= 1'b1;
            dmem_req_o        <= 1'b0;
            dmem_req_we_o     <= 1'b0;
            dmem_req_addr_o   <= 32'd0;
            dmem_req_be_o     <= 4'd0;
            dmem_req_wdata_o  <= 32'd0;
            wb_if_rdata_o     <= 32'd0;
            wb_if_rvalid_o    <= 1'b0;
            load_pending      <= 1'b0;
        end else begin
            // Writeback response: one-cycle latency after data-cache response
            if (dmem_rvalid_i) begin
                wb_if_rvalid_o <= 1'b1;
                wb_if_rdata_o  <= dmem_rsp_rdata_i;
            end else begin
                wb_if_rvalid_o <= 1'b0;
            end

            // Accept a new request from the EX stage
            if (req_ok) begin
                dmem_req_o       <= 1'b1;
                dmem_req_we_o    <= ex_if_we_i;
                dmem_req_addr_o  <= ex_addr;
                dmem_req_be_o    <= be_calc;
                dmem_req_wdata_o <= ex_if_we_i ? wdata_calc : 32'd0;
                ex_if_ready_o    <= 1'b0;
                load_pending     <= ~ex_if_we_i;
            end

            // Grant from data cache: deassert request
            if (dmem_req_o && dmem_gnt_i) begin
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

            // Load completes on response
            if (load_pending && dmem_rvalid_i) begin
                load_pending  <= 1'b0;
                ex_if_ready_o <= 1'b1;
            end
        end
    end

endmodule
