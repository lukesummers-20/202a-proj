// rtl/apb_dsp_unit.v
module apb_dsp_unit (
    input  wire        pclk,
    input  wire        presetn,
    input  wire [9:0]  paddr,
    input  wire        pselx,
    input  wire        penable,
    input  wire        pwrite,
    input  wire [7:0]  pwdata,
    output reg         pready,
    output reg  [7:0]  prdata,
    output reg         pslverr,
    output reg         sram_valid
);

    // FSM states
    localparam [1:0] IDLE        = 2'd0,
                     READ_STATE  = 2'd1,
                     WRITE_STATE = 2'd2;

    // Configuration register addresses
    localparam [9:0] ADDR_OPERAND_1    = 10'h000,
                     ADDR_OPERAND_2    = 10'h001,
                     ADDR_ENABLE       = 10'h002,
                     ADDR_WRITE_ADDR   = 10'h003,
                     ADDR_WRITE_DATA   = 10'h004,
                     ADDR_RESULT       = 10'h005;

    // Enable/mode values
    localparam [1:0] MODE_DISABLED = 2'd0,
                     MODE_ADD      = 2'd1,
                     MODE_MUL      = 2'd2,
                     MODE_WRITE    = 2'd3;

    reg [1:0]  state;
    reg [9:0]  r_operand_1;
    reg [9:0]  r_operand_2;
    reg [1:0]  r_Enable;
    reg [9:0]  r_write_address;
    reg [7:0]  r_write_data;
    reg [15:0] r_result;
    reg        wr_done;

    // 1 KB SRAM (1024 x 8)
    reg [7:0]  mem [0:1023];

    always @(posedge pclk or negedge presetn) begin
        if (!presetn) begin
            state           <= IDLE;
            pready          <= 1'b0;
            prdata          <= 8'h00;
            pslverr         <= 1'b0;
            sram_valid      <= 1'b0;
            r_operand_1     <= 10'd0;
            r_operand_2     <= 10'd0;
            r_Enable        <= 2'd0;
            r_write_address <= 10'd0;
            r_write_data    <= 8'd0;
            r_result        <= 16'd0;
            wr_done         <= 1'b0;
        end else begin
            // Default strobe/status values
            pready     <= 1'b0;
            pslverr    <= 1'b0;
            sram_valid <= 1'b0;

            // ---------------- APB FSM ----------------
            case (state)
                IDLE: begin
                    if (pselx && !penable) begin
                        state <= pwrite ? WRITE_STATE : READ_STATE;
                    end
                end

                READ_STATE: begin
                    pready <= 1'b1;
                    case (paddr)
                        ADDR_OPERAND_1:  prdata <= r_operand_1[7:0];
                        ADDR_OPERAND_2:  prdata <= r_operand_2[7:0];
                        ADDR_ENABLE:     prdata <= {6'd0, r_Enable};
                        ADDR_WRITE_ADDR: prdata <= r_write_address[7:0];
                        ADDR_WRITE_DATA: prdata <= r_write_data;
                        ADDR_RESULT:     prdata <= r_result[7:0];
                        default:         prdata <= mem[paddr];
                    endcase
                    state <= IDLE;
                end

                WRITE_STATE: begin
                    pready <= 1'b1;
                    case (paddr)
                        ADDR_OPERAND_1:  r_operand_1     <= {2'b00, pwdata};
                        ADDR_OPERAND_2:  r_operand_2     <= {2'b00, pwdata};
                        ADDR_ENABLE:     r_Enable        <= pwdata[1:0];
                        ADDR_WRITE_ADDR: r_write_address <= {2'b00, pwdata};
                        ADDR_WRITE_DATA: r_write_data    <= pwdata;
                        ADDR_RESULT: begin
                            // Result register is read-only
                            pslverr <= 1'b1;
                        end
                        default: begin
                            // Memory region (0x006 and above)
                            mem[paddr] <= pwdata;
                        end
                    endcase
                    state <= IDLE;
                end

                default: state <= IDLE;
            endcase

            // ---------------- Data Writing Mode ----------------
            if (r_Enable == MODE_WRITE) begin
                if (!wr_done) begin
                    mem[r_write_address] <= r_write_data;
                    sram_valid           <= 1'b1;
                    wr_done              <= 1'b1;
                end
            end else begin
                wr_done <= 1'b0;
            end

            // ---------------- Arithmetic Modes ----------------
            if (r_Enable == MODE_ADD) begin
                r_result <= {8'd0, mem[r_operand_1]} + {8'd0, mem[r_operand_2]};
            end else if (r_Enable == MODE_MUL) begin
                r_result <= mem[r_operand_1] * mem[r_operand_2];
            end
        end
    end

endmodule
