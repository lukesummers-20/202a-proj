module apb_dsp_unit (
    input              pclk,
    input              presetn,

    // APB slave interface
    input      [9:0]   paddr,
    input              pselx,
    input              penable,
    input              pwrite,
    input      [7:0]   pwdata,
    output reg         pready,
    output reg [7:0]   prdata,
    output reg         pslverr,

    // SRAM interface
    output reg         sram_valid
);

    // Register / memory address map
    localparam [9:0] ADDR_OPERAND_1    = 10'h000;
    localparam [9:0] ADDR_OPERAND_2    = 10'h001;
    localparam [9:0] ADDR_ENABLE       = 10'h002;
    localparam [9:0] ADDR_WRITE_ADDR   = 10'h003;
    localparam [9:0] ADDR_WRITE_DATA   = 10'h004;
    localparam [9:0] ADDR_RESULT       = 10'h005;

    // Enable modes
    localparam [7:0] MODE_DISABLE      = 8'd0;
    localparam [7:0] MODE_ADD          = 8'd1;
    localparam [7:0] MODE_MUL          = 8'd2;
    localparam [7:0] MODE_WRITE        = 8'd3;

    // FSM states
    localparam [1:0] IDLE        = 2'd0;
    localparam [1:0] READ_STATE  = 2'd1;
    localparam [1:0] WRITE_STATE = 2'd2;

    reg [1:0] state;

    reg [9:0] r_operand_1;
    reg [9:0] r_operand_2;
    reg [7:0] r_Enable;
    reg [9:0] r_write_address;
    reg [7:0] r_write_data;
    reg [7:0] r_result;

    // 1 KB memory (8-bit wide, 1024 locations)
    reg [7:0] mem [0:1023];

    // Combinational operand fetch and arithmetic
    wire [7:0]  op_a = mem[r_operand_1];
    wire [7:0]  op_b = mem[r_operand_2];
    wire [7:0]  sum  = op_a + op_b;
    wire [15:0] prod = op_a * op_b;

    always @(posedge pclk or negedge presetn) begin
        if (!presetn) begin
            state           <= IDLE;
            pready          <= 1'b0;
            prdata          <= 8'h00;
            pslverr         <= 1'b0;
            sram_valid      <= 1'b0;
            r_operand_1     <= 10'd0;
            r_operand_2     <= 10'd0;
            r_Enable        <= 8'd0;
            r_write_address <= 10'd0;
            r_write_data    <= 8'd0;
            r_result        <= 8'd0;
        end else begin
            pready     <= 1'b1;
            pslverr    <= 1'b0;
            sram_valid <= 1'b0;

            case (state)
                IDLE: begin
                    if (pselx && !penable) begin
                        if (pwrite)
                            state <= WRITE_STATE;
                        else
                            state <= READ_STATE;
                    end
                end

                READ_STATE: begin
                    case (paddr)
                        ADDR_OPERAND_1:  prdata <= r_operand_1[7:0];
                        ADDR_OPERAND_2:  prdata <= r_operand_2[7:0];
                        ADDR_ENABLE:     prdata <= r_Enable;
                        ADDR_WRITE_ADDR: prdata <= r_write_address[7:0];
                        ADDR_WRITE_DATA: prdata <= r_write_data;
                        ADDR_RESULT:     prdata <= r_result;
                        default:         prdata <= mem[paddr];
                    endcase
                    state <= IDLE;
                end

                WRITE_STATE: begin
                    case (paddr)
                        ADDR_OPERAND_1:  r_operand_1     <= {2'b00, pwdata};
                        ADDR_OPERAND_2:  r_operand_2     <= {2'b00, pwdata};
                        ADDR_ENABLE:     r_Enable        <= pwdata;
                        ADDR_WRITE_ADDR: r_write_address <= {2'b00, pwdata};
                        ADDR_WRITE_DATA: r_write_data    <= pwdata;
                        ADDR_RESULT:     pslverr         <= 1'b1; // result is read-only
                        default:         mem[paddr]      <= pwdata;
                    endcase
                    state <= IDLE;
                end

                default: state <= IDLE;
            endcase

            // DSP operation controlled by r_Enable
            case (r_Enable)
                MODE_ADD: r_result <= sum;
                MODE_MUL: r_result <= prod[7:0];
                MODE_WRITE: begin
                    mem[r_write_address] <= r_write_data;
                    sram_valid           <= 1'b1;
                end
                default: ;
            endcase
        end
    end

endmodule
