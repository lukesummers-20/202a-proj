module apb_dsp_unit (
    // Clock and reset
    input  wire        pclk,
    input  wire        presetn,

    // APB interface
    input  wire [9:0]  paddr,
    input  wire        pselx,
    input  wire        penable,
    input  wire        pwrite,
    input  wire [7:0]  pwdata,
    output reg         pready,
    output reg  [7:0]  prdata,
    output reg         pslverr,

    // SRAM interface
    output reg         sram_valid
);

    // FSM states
    localparam [1:0] IDLE        = 2'd0,
                     READ_STATE  = 2'd1,
                     WRITE_STATE = 2'd2;

    // Register addresses
    localparam [9:0] ADDR_OPERAND_1     = 10'h000,
                     ADDR_OPERAND_2     = 10'h001,
                     ADDR_ENABLE        = 10'h002,
                     ADDR_WRITE_ADDR    = 10'h003,
                     ADDR_WRITE_DATA    = 10'h004,
                     ADDR_RESULT        = 10'h005;

    // Enable modes
    localparam [1:0] MODE_DISABLE  = 2'd0,
                     MODE_ADD      = 2'd1,
                     MODE_MUL      = 2'd2,
                     MODE_WRITE    = 2'd3;

    reg [1:0]  state;
    reg [9:0]  r_operand_1;
    reg [9:0]  r_operand_2;
    reg [1:0]  r_Enable;
    reg [9:0]  r_write_address;
    reg [7:0]  r_write_data;
    reg [7:0]  r_result;

    // 1 KB memory
    reg [7:0]  mem [0:1023];

    reg [7:0]  read_value;

    // Read multiplexer
    always @(*) begin
        case (paddr)
            ADDR_OPERAND_1:  read_value = r_operand_1[7:0];
            ADDR_OPERAND_2:  read_value = r_operand_2[7:0];
            ADDR_ENABLE:     read_value = {6'b0, r_Enable};
            ADDR_WRITE_ADDR: read_value = r_write_address[7:0];
            ADDR_WRITE_DATA: read_value = r_write_data;
            ADDR_RESULT:     read_value = r_result;
            default:         read_value = mem[paddr];
        endcase
    end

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
            r_result        <= 8'd0;
        end else begin
            // Default output values
            pready     <= 1'b0;
            pslverr    <= 1'b0;
            sram_valid <= 1'b0;

            // APB FSM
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
                    pready  <= 1'b1;
                    prdata  <= read_value;
                    state   <= IDLE;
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
                            mem[paddr] <= pwdata;
                        end
                    endcase
                    state <= IDLE;
                end

                default: state <= IDLE;
            endcase

            // DSP operations
            case (r_Enable)
                MODE_ADD: begin
                    r_result <= mem[r_operand_1] + mem[r_operand_2];
                end

                MODE_MUL: begin
                    r_result <= mem[r_operand_1] * mem[r_operand_2];
                end

                MODE_WRITE: begin
                    mem[r_write_address] <= r_write_data;
                    sram_valid           <= 1'b1;
                end

                default: begin
                    // DSP disabled
                end
            endcase
        end
    end

endmodule
