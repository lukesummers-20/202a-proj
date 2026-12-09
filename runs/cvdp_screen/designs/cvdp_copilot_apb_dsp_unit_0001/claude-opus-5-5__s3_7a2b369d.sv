module apb_dsp_unit (
    input  wire        pclk,
    input  wire        presetn,
    input  wire [9:0]  paddr,
    input  wire        pselx,
    input  wire        penable,
    input  wire        pwrite,
    input  wire [7:0]  pwdata,
    input  wire        sram_valid,
    output reg         pready,
    output reg  [7:0]  prdata,
    output reg         pslverr
);

    // Register addresses
    localparam [9:0] ADDR_OPERAND_1   = 10'h000;
    localparam [9:0] ADDR_OPERAND_2   = 10'h001;
    localparam [9:0] ADDR_ENABLE      = 10'h002;
    localparam [9:0] ADDR_WRITE_ADDR  = 10'h003;
    localparam [9:0] ADDR_WRITE_DATA  = 10'h004;
    localparam [9:0] ADDR_RESULT      = 10'h005;

    // Modes
    localparam [1:0] MODE_DISABLED = 2'd0;
    localparam [1:0] MODE_ADD      = 2'd1;
    localparam [1:0] MODE_MUL      = 2'd2;
    localparam [1:0] MODE_WRITE    = 2'd3;

    // FSM states
    localparam [1:0] IDLE        = 2'd0;
    localparam [1:0] WRITE_STATE = 2'd1;
    localparam [1:0] READ_STATE  = 2'd2;

    reg [1:0]  state;

    // Configuration registers
    reg [9:0]  r_operand_1;
    reg [9:0]  r_operand_2;
    reg [1:0]  r_Enable;
    reg [31:0] r_write_address;
    reg [31:0] r_write_data;
    reg [7:0]  r_result;

    // 1 KB SRAM
    reg [7:0]  mem [0:1023];

    integer i;
    initial begin
        for (i = 0; i < 1024; i = i + 1)
            mem[i] = 8'h00;
    end

    // SRAM write on positive edge of sram_valid (write mode only)
    always @(posedge sram_valid) begin
        if (r_Enable == MODE_WRITE)
            mem[r_write_address[9:0]] <= r_write_data[7:0];
    end

    // DSP computation
    wire [7:0]  op_a = mem[r_operand_1];
    wire [7:0]  op_b = mem[r_operand_2];
    wire [15:0] mul_res = op_a * op_b;
    wire [8:0]  add_res = op_a + op_b;

    always @(posedge pclk or negedge presetn) begin
        if (!presetn) begin
            r_result <= 8'h00;
        end else begin
            case (r_Enable)
                MODE_ADD: r_result <= add_res[7:0];
                MODE_MUL: r_result <= mul_res[7:0];
                default:  r_result <= r_result;
            endcase
        end
    end

    // APB FSM
    always @(posedge pclk or negedge presetn) begin
        if (!presetn) begin
            state           <= IDLE;
            pready          <= 1'b0;
            pslverr         <= 1'b0;
            prdata          <= 8'h00;
            r_operand_1     <= 10'd0;
            r_operand_2     <= 10'd0;
            r_Enable        <= 2'd0;
            r_write_address <= 32'h00000000;
            r_write_data    <= 32'h00000000;
        end else begin
            pready <= 1'b1;
            case (state)
                IDLE: begin
                    pslverr <= 1'b0;
                    if (pselx && !penable) begin
                        state <= pwrite ? WRITE_STATE : READ_STATE;
                    end
                end

                WRITE_STATE: begin
                    if (pselx && penable) begin
                        pslverr <= 1'b0;
                        case (paddr)
                            ADDR_OPERAND_1:  r_operand_1     <= {2'b00, pwdata};
                            ADDR_OPERAND_2:  r_operand_2     <= {2'b00, pwdata};
                            ADDR_ENABLE:     r_Enable        <= pwdata[1:0];
                            ADDR_WRITE_ADDR: r_write_address <= {24'h000000, pwdata};
                            ADDR_WRITE_DATA: r_write_data    <= {24'h000000, pwdata};
                            ADDR_RESULT:     ; // read-only result register
                            default:         pslverr <= 1'b1;
                        endcase
                    end
                    state <= IDLE;
                end

                READ_STATE: begin
                    if (pselx && penable) begin
                        pslverr <= 1'b0;
                        case (paddr)
                            ADDR_OPERAND_1:  prdata <= r_operand_1[7:0];
                            ADDR_OPERAND_2:  prdata <= r_operand_2[7:0];
                            ADDR_ENABLE:     prdata <= {6'd0, r_Enable};
                            ADDR_WRITE_ADDR: prdata <= r_write_address[7:0];
                            ADDR_WRITE_DATA: prdata <= r_write_data[7:0];
                            ADDR_RESULT:     prdata <= r_result;
                            default: begin
                                prdata  <= 8'h00;
                                pslverr <= 1'b1;
                            end
                        endcase
                    end
                    state <= IDLE;
                end

                default: state <= IDLE;
            endcase
        end
    end

endmodule
