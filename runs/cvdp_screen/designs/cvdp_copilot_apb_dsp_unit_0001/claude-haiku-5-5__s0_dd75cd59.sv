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

    // Register address map
    localparam [9:0] ADDR_OPERAND_1    = 10'h000;
    localparam [9:0] ADDR_OPERAND_2    = 10'h001;
    localparam [9:0] ADDR_ENABLE       = 10'h002;
    localparam [9:0] ADDR_WRITE_ADDR   = 10'h003;
    localparam [9:0] ADDR_WRITE_DATA   = 10'h004;
    localparam [9:0] ADDR_RESULT       = 10'h005;

    // Enable modes
    localparam [1:0] MODE_DISABLE  = 2'd0;
    localparam [1:0] MODE_ADD      = 2'd1;
    localparam [1:0] MODE_MUL      = 2'd2;
    localparam [1:0] MODE_WRITE    = 2'd3;

    // FSM states
    localparam [1:0] IDLE        = 2'd0;
    localparam [1:0] READ_STATE  = 2'd1;
    localparam [1:0] WRITE_STATE = 2'd2;

    reg [1:0] state;

    // Configuration registers
    reg [9:0] r_operand_1;
    reg [9:0] r_operand_2;
    reg [1:0] r_Enable;
    reg [9:0] r_write_address;
    reg [7:0] r_write_data;

    // Result register (address 0x5)
    reg [7:0] r_result;

    // 1 KB memory
    reg [7:0] mem [0:1023];

    integer i;

    reg [15:0] sum_tmp;
    reg [15:0] prod_tmp;

    // Read data mux
    reg [7:0] read_value;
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
            for (i = 0; i < 1024; i = i + 1) begin
                mem[i] <= 8'd0;
            end
        end else begin
            // Default per-cycle pulses
            pready     <= 1'b0;
            pslverr    <= 1'b0;
            sram_valid <= 1'b0;

            // DSP arithmetic operations (result stored in r_result, address 0x5)
            if (r_Enable == MODE_ADD) begin
                sum_tmp  = {8'd0, mem[r_operand_1[9:0]]} + {8'd0, mem[r_operand_2[9:0]]};
                r_result <= sum_tmp[7:0];
            end else if (r_Enable == MODE_MUL) begin
                prod_tmp = mem[r_operand_1[9:0]] * mem[r_operand_2[9:0]];
                r_result <= prod_tmp[7:0];
            end

            case (state)
                IDLE: begin
                    if (pselx) begin
                        if (pwrite)
                            state <= WRITE_STATE;
                        else
                            state <= READ_STATE;
                    end
                end

                READ_STATE: begin
                    prdata <= read_value;
                    pready <= 1'b1;
                    state  <= IDLE;
                end

                WRITE_STATE: begin
                    pready <= 1'b1;
                    state  <= IDLE;
                    case (paddr)
                        ADDR_OPERAND_1: begin
                            r_operand_1 <= {2'b00, pwdata};
                        end
                        ADDR_OPERAND_2: begin
                            r_operand_2 <= {2'b00, pwdata};
                        end
                        ADDR_ENABLE: begin
                            r_Enable <= pwdata[1:0];
                        end
                        ADDR_WRITE_ADDR: begin
                            r_write_address <= {2'b00, pwdata};
                        end
                        ADDR_WRITE_DATA: begin
                            r_write_data <= pwdata;
                            // Data writing mode: commit data to memory
                            if (r_Enable == MODE_WRITE) begin
                                mem[r_write_address[9:0]] <= pwdata;
                                sram_valid                <= 1'b1;
                            end
                        end
                        ADDR_RESULT: begin
                            // Result register is read-only
                            pslverr <= 1'b1;
                        end
                        default: begin
                            // Memory region (0x006 - 0x3FF)
                            mem[paddr[9:0]] <= pwdata;
                        end
                    endcase
                end

                default: begin
                    state <= IDLE;
                end
            endcase
        end
    end

endmodule
