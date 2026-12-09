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

    // FSM states
    localparam IDLE        = 2'd0;
    localparam READ_STATE  = 2'd1;
    localparam WRITE_STATE = 2'd2;

    // Register addresses
    localparam ADDR_OP1    = 10'h0;
    localparam ADDR_OP2    = 10'h1;
    localparam ADDR_EN     = 10'h2;
    localparam ADDR_WADDR  = 10'h3;
    localparam ADDR_WDATA  = 10'h4;
    localparam ADDR_RESULT = 10'h5;

    reg [1:0] state;

    // Configuration registers
    reg [9:0] r_operand_1;
    reg [9:0] r_operand_2;
    reg [1:0] r_Enable;
    reg [9:0] r_write_address;
    reg [7:0] r_write_data;

    // 1KB SRAM
    reg [7:0] mem [0:1023];

    integer i;
    initial begin
        for (i = 0; i < 1024; i = i + 1)
            mem[i] = 8'h00;
    end

    // SRAM write on positive edge of sram_valid
    always @(posedge sram_valid) begin
        if (r_Enable == 2'd3)
            mem[r_write_address] <= r_write_data;
    end

    // DSP computation
    wire [7:0]  op_a = mem[r_operand_1];
    wire [7:0]  op_b = mem[r_operand_2];
    wire [15:0] prod = op_a * op_b;
    reg  [7:0]  dsp_result;

    always @(*) begin
        case (r_Enable)
            2'd1:    dsp_result = op_a + op_b;
            2'd2:    dsp_result = prod[7:0];
            default: dsp_result = 8'h00;
        endcase
    end

    // APB interface
    always @(posedge pclk or negedge presetn) begin
        if (!presetn) begin
            state           <= IDLE;
            pready          <= 1'b0;
            pslverr         <= 1'b0;
            prdata          <= 8'h00;
            r_operand_1     <= 10'h0;
            r_operand_2     <= 10'h0;
            r_Enable        <= 2'd0;
            r_write_address <= 10'h0;
            r_write_data    <= 8'h00;
        end else begin
            pready <= 1'b1;
            case (state)
                IDLE: begin
                    pslverr <= 1'b0;
                    if (pselx && !penable) begin
                        state <= pwrite ? WRITE_STATE : READ_STATE;
                    end else if (pselx && penable) begin
                        // Access phase without observed setup: handle directly
                        if (pwrite) begin
                            case (paddr)
                                ADDR_OP1:    r_operand_1     <= {2'b00, pwdata};
                                ADDR_OP2:    r_operand_2     <= {2'b00, pwdata};
                                ADDR_EN:     r_Enable        <= pwdata[1:0];
                                ADDR_WADDR:  r_write_address <= {2'b00, pwdata};
                                ADDR_WDATA:  r_write_data    <= pwdata;
                                ADDR_RESULT: ;
                                default:     pslverr <= 1'b1;
                            endcase
                        end else begin
                            case (paddr)
                                ADDR_OP1:    prdata <= r_operand_1[7:0];
                                ADDR_OP2:    prdata <= r_operand_2[7:0];
                                ADDR_EN:     prdata <= {6'b0, r_Enable};
                                ADDR_WADDR:  prdata <= r_write_address[7:0];
                                ADDR_WDATA:  prdata <= r_write_data;
                                ADDR_RESULT: prdata <= dsp_result;
                                default: begin
                                    prdata  <= 8'h00;
                                    pslverr <= 1'b1;
                                end
                            endcase
                        end
                    end
                end

                READ_STATE: begin
                    if (pselx && penable) begin
                        pslverr <= 1'b0;
                        case (paddr)
                            ADDR_OP1:    prdata <= r_operand_1[7:0];
                            ADDR_OP2:    prdata <= r_operand_2[7:0];
                            ADDR_EN:     prdata <= {6'b0, r_Enable};
                            ADDR_WADDR:  prdata <= r_write_address[7:0];
                            ADDR_WDATA:  prdata <= r_write_data;
                            ADDR_RESULT: prdata <= dsp_result;
                            default: begin
                                prdata  <= 8'h00;
                                pslverr <= 1'b1;
                            end
                        endcase
                    end
                    state <= IDLE;
                end

                WRITE_STATE: begin
                    if (pselx && penable) begin
                        pslverr <= 1'b0;
                        case (paddr)
                            ADDR_OP1:    r_operand_1     <= {2'b00, pwdata};
                            ADDR_OP2:    r_operand_2     <= {2'b00, pwdata};
                            ADDR_EN:     r_Enable        <= pwdata[1:0];
                            ADDR_WADDR:  r_write_address <= {2'b00, pwdata};
                            ADDR_WDATA:  r_write_data    <= pwdata;
                            ADDR_RESULT: ;
                            default:     pslverr <= 1'b1;
                        endcase
                    end
                    state <= IDLE;
                end

                default: state <= IDLE;
            endcase
        end
    end

endmodule
