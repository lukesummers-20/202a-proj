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

    // Access type encodings
    localparam logic [1:0] TYPE_BYTE = 2'b00;
    localparam logic [1:0] TYPE_HALF = 2'b01;
    localparam logic [1:0] TYPE_WORD = 2'b10;

    // FSM states
    typedef enum logic [1:0] {
        ST_IDLE = 2'd0,   // ready for new requests
        ST_REQ  = 2'd1,   // request driven to data cache, waiting for grant
        ST_RSP  = 2'd2    // load granted, waiting for read response
    } state_t;

    state_t state_q;

    // Combinational address / byte-enable decode
    logic [31:0] addr_c;
    logic [3:0]  be_c;
    logic        aligned_ok;

    assign addr_c = ex_if_addr_base_i + ex_if_addr_offset_i;

    always_comb begin
        be_c       = 4'b0000;
        aligned_ok = 1'b0;
        unique case (ex_if_type_i)
            TYPE_BYTE: begin
                aligned_ok = 1'b1;
                be_c       = 4'b0001 << addr_c[1:0];
            end
            TYPE_HALF: begin
                // Must be aligned to 2 bytes (addr[0] == 0)
                if (addr_c[0] == 1'b0) begin
                    aligned_ok = 1'b1;
                    be_c       = addr_c[1] ? 4'b1100 : 4'b0011;
                end
            end
            TYPE_WORD: begin
                // Must be aligned to 4 bytes
                if (addr_c[1:0] == 2'b00) begin
                    aligned_ok = 1'b1;
                    be_c       = 4'b1111;
                end
            end
            default: begin
                aligned_ok = 1'b0;
                be_c       = 4'b0000;
            end
        endcase
    end

    wire accept_req = ex_if_req_i && ex_if_ready_o && aligned_ok;

    // Sequential control logic
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state_q         <= ST_IDLE;
            ex_if_ready_o   <= 1'b1;
            dmem_req_o      <= 1'b0;
            dmem_req_we_o   <= 1'b0;
            dmem_req_addr_o <= 32'd0;
            dmem_req_be_o   <= 4'd0;
            dmem_req_wdata_o<= 32'd0;
            wb_if_rdata_o   <= 32'd0;
            wb_if_rvalid_o  <= 1'b0;
        end
        else begin
            // Default: response valid is a one-cycle pulse
            wb_if_rvalid_o <= 1'b0;

            unique case (state_q)
                ST_IDLE: begin
                    ex_if_ready_o <= 1'b1;
                    if (accept_req) begin
                        dmem_req_o       <= 1'b1;
                        dmem_req_we_o    <= ex_if_we_i;
                        dmem_req_addr_o  <= addr_c;
                        dmem_req_be_o    <= be_c;
                        dmem_req_wdata_o <= ex_if_we_i ? ex_if_wdata_i : 32'd0;
                        ex_if_ready_o    <= 1'b0;
                        state_q          <= ST_REQ;
                    end
                end

                ST_REQ: begin
                    ex_if_ready_o <= 1'b0;
                    if (dmem_gnt_i) begin
                        dmem_req_o       <= 1'b0;
                        dmem_req_we_o    <= 1'b0;
                        dmem_req_addr_o  <= 32'd0;
                        dmem_req_be_o    <= 4'd0;
                        dmem_req_wdata_o <= 32'd0;
                        if (dmem_req_we_o) begin
                            // Store completed on grant
                            ex_if_ready_o <= 1'b1;
                            state_q       <= ST_IDLE;
                        end
                        else begin
                            // Load: wait for read response
                            state_q       <= ST_RSP;
                        end
                    end
                end

                ST_RSP: begin
                    ex_if_ready_o <= 1'b0;
                    if (dmem_rvalid_i) begin
                        wb_if_rdata_o  <= dmem_rsp_rdata_i;
                        wb_if_rvalid_o <= 1'b1;
                        ex_if_ready_o  <= 1'b1;
                        state_q        <= ST_IDLE;
                    end
                end

                default: begin
                    state_q <= ST_IDLE;
                end
            endcase
        end
    end

endmodule
