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
    localparam [1:0] READ_STATE  = 2'd1;
    localparam [1:0] WRITE_STATE = 2'd2;

    reg [1:0] state;

    // Configuration registers
    reg [7:0] r_operand_1;
    reg [7:0] r_operand_2;
    reg [7:0] r_Enable;
    reg [7:0] r_write_address;
    reg [7:0] r_write_data;
    reg [7:0] r_result;

    // 1KB SRAM
    reg [7:0] mem [0:1023];

    integer i;
    initial begin
        for (i = 0; i < 1024; i = i + 1)
            mem[i] = 8'h00;
    end

    // SRAM write on rising edge of sram_valid (write mode only)
    always @(posedge sram_valid) begin
        if (r_Enable[1:0] == MODE_WRITE && r_Enable[7:2] == 6'd0)
            mem[{2'b00, r_write_address}] <= r_write_data;
    end

    // Operand fetch
    wire [7:0] op_a = mem[{2'b00, r_operand_1}];
    wire [7:0] op_b = mem[{2'b00, r_operand_2}];

    // DSP computation
    always @(posedge pclk or negedge presetn) begin
        if (!presetn) begin
            r_result <= 8'h00;
        end else begin
            case (r_Enable)
                8'd1: r_result <= op_a + op_b;
                8'd2: r_result <= op_a * op_b;
                default: r_result <= r_result;
            endcase
        end
    end

    // APB access
    wire access = pselx & penable;

    always @(posedge pclk or negedge presetn) begin
        if (!presetn) begin
            state           <= IDLE;
            pready          <= 1'b0;
            prdata          <= 8'h00;
            pslverr         <= 1'b0;
            r_operand_1     <= 8'h00;
            r_operand_2     <= 8'h00;
            r_Enable        <= 8'h00;
            r_write_address <= 8'h00;
            r_write_data    <= 8'h00;
        end else begin
            pready <= 1'b1;
            case (state)
                IDLE: begin
                    if (pselx && !penable) begin
                        pslverr <= 1'b0;
                        state   <= pwrite ? WRITE_STATE : READ_STATE;
                    end else if (access) begin
                        // Access without separate setup cycle
                        if (pwrite) begin
                            pslverr <= 1'b0;
                            case (paddr)
                                ADDR_OPERAND_1:  r_operand_1     <= pwdata;
                                ADDR_OPERAND_2:  r_operand_2     <= pwdata;
                                ADDR_ENABLE:     r_Enable        <= pwdata;
                                ADDR_WRITE_ADDR: r_write_address <= pwdata;
                                ADDR_WRITE_DATA: r_write_data    <= pwdata;
                                ADDR_RESULT:     ;
                                default:         pslverr <= 1'b1;
                            endcase
                        end else begin
                            pslverr <= 1'b0;
                            case (paddr)
                                ADDR_OPERAND_1:  prdata <= r_operand_1;
                                ADDR_OPERAND_2:  prdata <= r_operand_2;
                                ADDR_ENABLE:     prdata <= r_Enable;
                                ADDR_WRITE_ADDR: prdata <= r_write_address;
                                ADDR_WRITE_DATA: prdata <= r_write_data;
                                ADDR_RESULT:     prdata <= r_result;
                                default: begin
                                    prdata  <= 8'h00;
                                    pslverr <= 1'b1;
                                end
                            endcase
                        end
                    end
                end

                WRITE_STATE: begin
                    if (access) begin
                        pslverr <= 1'b0;
                        case (paddr)
                            ADDR_OPERAND_1:  r_operand_1     <= pwdata;
                            ADDR_OPERAND_2:  r_operand_2     <= pwdata;
                            ADDR_ENABLE:     r_Enable        <= pwdata;
                            ADDR_WRITE_ADDR: r_write_address <= pwdata;
                            ADDR_WRITE_DATA: r_write_data    <= pwdata;
                            ADDR_RESULT:     ;
                            default:         pslverr <= 1'b1;
                        endcase
                        state <= IDLE;
                    end else if (!pselx) begin
                        state <= IDLE;
                    end
                end

                READ_STATE: begin
                    if (access) begin
                        pslverr <= 1'b0;
                        case (paddr)
                            ADDR_OPERAND_1:  prdata <= r_operand_1;
                            ADDR_OPERAND_2:  prdata <= r_operand_2;
                            ADDR_ENABLE:     prdata <= r_Enable;
                            ADDR_WRITE_ADDR: prdata <= r_write_address;
                            ADDR_WRITE_DATA: prdata <= r_write_data;
                            ADDR_RESULT:     prdata <= r_result;
                            default: begin
                                prdata  <= 8'h00;
                                pslverr <= 1'b1;
                            end
                        endcase
                        state <= IDLE;
                    end else if (!pselx) begin
                        state <= IDLE;
                    end
                end

                default: state <= IDLE;
            endcase
        end
    end

endmodule
