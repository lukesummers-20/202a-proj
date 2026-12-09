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

    // Type encodings
    localparam logic [1:0] TYPE_BYTE = 2'b00;
    localparam logic [1:0] TYPE_HALF = 2'b01;
    localparam logic [1:0] TYPE_WORD = 2'b10;

    logic [31:0] ex_addr;
    logic        addr_ok;
    logic [3:0]  be_c;
    logic [31:0] wdata_c;
    logic [4:0]  byte_shift;
    logic        accept;

    logic        waiting_rsp;   // load granted, waiting for dmem_rvalid_i

    // Combinational effective address
    assign ex_addr = ex_if_addr_base_i + ex_if_addr_offset_i;

    // Byte shift amount (in bits) for lane placement
    assign byte_shift = {ex_addr[1:0], 3'b000};

    // Byte enables, lane-aligned write data, and alignment check
    always_comb begin
        be_c     = 4'b0000;
        wdata_c  = 32'h0000_0000;
        addr_ok  = 1'b0;

        case (ex_if_type_i)
            TYPE_BYTE: begin
                addr_ok = 1'b1;
                be_c    = 4'b0001 << ex_addr[1:0];
                wdata_c = ex_if_wdata_i << byte_shift;
            end

            TYPE_HALF: begin
                addr_ok = ~ex_addr[0];
                be_c    = ex_addr[1] ? 4'b1100 : 4'b0011;
                wdata_c = ex_addr[1] ? {ex_if_wdata_i[15:0], 16'h0000}
                                     : {16'h0000, ex_if_wdata_i[15:0]};
            end

            TYPE_WORD: begin
                addr_ok = (ex_addr[1:0] == 2'b00);
                be_c    = 4'b1111;
                wdata_c = ex_if_wdata_i;
            end

            default: begin
                addr_ok = 1'b0;
                be_c    = 4'b0000;
                wdata_c = 32'h0000_0000;
            end
        endcase
    end

    // Request is accepted only when LSU is ready and access is valid
    assign accept = ex_if_req_i & ex_if_ready_o & addr_ok;

    // Sequential control
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            dmem_req_o        <= 1'b0;
            dmem_req_we_o     <= 1'b0;
            dmem_req_addr_o   <= 32'h0000_0000;
            dmem_req_be_o     <= 4'b0000;
            dmem_req_wdata_o  <= 32'h0000_0000;
            ex_if_ready_o     <= 1'b1;
            waiting_rsp       <= 1'b0;
            wb_if_rdata_o     <= 32'h0000_0000;
            wb_if_rvalid_o    <= 1'b0;
        end else begin
            // Default: writeback valid pulses for one cycle only
            wb_if_rvalid_o <= 1'b0;

            if (accept) begin
                // Launch request to data cache (registered, one-cycle latency)
                dmem_req_o       <= 1'b1;
                dmem_req_we_o    <= ex_if_we_i;
                dmem_req_addr_o  <= ex_addr;
                dmem_req_be_o    <= be_c;
                dmem_req_wdata_o <= ex_if_we_i ? wdata_c : 32'h0000_0000;
                ex_if_ready_o    <= 1'b0;
            end else if (dmem_req_o && dmem_gnt_i) begin
                // Request granted: drop request signals
                dmem_req_o       <= 1'b0;
                dmem_req_we_o    <= 1'b0;
                dmem_req_addr_o  <= 32'h0000_0000;
                dmem_req_be_o    <= 4'b0000;
                dmem_req_wdata_o <= 32'h0000_0000;

                if (dmem_req_we_o) begin
                    // Store completes at grant
                    ex_if_ready_o <= 1'b1;
                end else begin
                    // Load waits for response
                    waiting_rsp <= 1'b1;
                end
            end

            // Load response handling
            if (waiting_rsp && dmem_rvalid_i) begin
                waiting_rsp    <= 1'b0;
                ex_if_ready_o  <= 1'b1;
                wb_if_rdata_o  <= dmem_rsp_rdata_i;
                wb_if_rvalid_o <= 1'b1;
            end
        end
    end

endmodule
