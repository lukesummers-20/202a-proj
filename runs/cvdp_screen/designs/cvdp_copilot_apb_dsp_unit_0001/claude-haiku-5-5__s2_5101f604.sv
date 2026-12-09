// rtl/apb_dsp_unit.v
// APB interface for DSP configuration registers, result register and 1 KB memory
//
// Register map (paddr):
//   0x0 r_operand_1       (R/W)  first operand memory address
//   0x1 r_operand_2       (R/W)  second operand memory address
//   0x2 r_Enable          (R/W)  0: disabled, 1: add, 2: multiply, 3: data write
//   0x3 r_write_address   (R/W)  destination memory address for write mode
//   0x4 r_write_data      (R/W)  data for write mode
//   0x5 result            (R)    arithmetic result (written by DSP only)
//   0x6..0x3FF            memory (R/W via APB)

module apb_dsp_unit (
    input              pclk,
    input              presetn,
    input      [9:0]   paddr,
    input              pselx,
    input              penable,
    input              pwrite,
    input      [7:0]   pwdata,
    output reg         pready,
    output reg [7:0]   prdata,
    output reg         pslverr,
    output reg         sram_valid
);

    localparam [1:0] IDLE        = 2'd0,
                     READ_STATE  = 2'd1,
                     WRITE_STATE = 2'd2;

    localparam [9:0] ADDR_OP1    = 10'h000,
                     ADDR_OP2    = 10'h001,
                     ADDR_EN     = 10'h002,
                     ADDR_WADDR  = 10'h003,
                     ADDR_WDATA  = 10'h004,
                     ADDR_RESULT = 10'h005;

    localparam [1:0] MODE_DIS    = 2'd0,
                     MODE_ADD    = 2'd1,
                     MODE_MUL    = 2'd2,
                     MODE_WRITE  = 2'd3;

    reg [1:0]  state;
    reg [1:0]  next_state;

    reg [9:0]  r_operand_1;
    reg [9:0]  r_operand_2;
    reg [1:0]  r_Enable;
    reg [9:0]  r_write_address;
    reg [7:0]  r_write_data;

    reg [7:0]  mem [0:1023];

    // ------------------------------------------------------------------
    // APB state machine
    // ------------------------------------------------------------------
    always @(posedge pclk or negedge presetn) begin
        if (!presetn)
            state <= IDLE;
        else
            state <= next_state;
    end

    always @(*) begin
        next_state = state;
        case (state)
            IDLE: begin
                if (pselx && !penable) begin
                    if (pwrite)
                        next_state = WRITE_STATE;
                    else
                        next_state = READ_STATE;
                end
            end
            READ_STATE:  next_state = IDLE;
            WRITE_STATE: next_state = IDLE;
            default:     next_state = IDLE;
        endcase
    end

    // ------------------------------------------------------------------
    // Datapath: configuration registers, memory, arithmetic, SRAM strobe
    // ------------------------------------------------------------------
    always @(posedge pclk or negedge presetn) begin
        if (!presetn) begin
            pready        <= 1'b0;
            prdata        <= 8'h00;
            pslverr       <= 1'b0;
            sram_valid    <= 1'b0;
            r_operand_1   <= 10'd0;
            r_operand_2   <= 10'd0;
            r_Enable      <= 2'd0;
            r_write_address <= 10'd0;
            r_write_data  <= 8'd0;
        end else begin
            // Default values each cycle
            pready     <= 1'b0;
            pslverr    <= 1'b0;
            sram_valid <= 1'b0;

            // SRAM write: data latched to memory when sram_valid is high
            if (sram_valid && (r_Enable == MODE_WRITE))
                mem[r_write_address] <= r_write_data;

            // APB transaction handling
            case (state)
                READ_STATE: begin
                    pready <= 1'b1;
                    case (paddr)
                        ADDR_OP1:    prdata <= r_operand_1[7:0];
                        ADDR_OP2:    prdata <= r_operand_2[7:0];
                        ADDR_EN:     prdata <= {6'b0, r_Enable};
                        ADDR_WADDR:  prdata <= r_write_address[7:0];
                        ADDR_WDATA:  prdata <= r_write_data;
                        default:     prdata <= mem[paddr]; // includes result at 0x5
                    endcase
                end

                WRITE_STATE: begin
                    pready <= 1'b1;
                    case (paddr)
                        ADDR_OP1:    r_operand_1      <= {2'b00, pwdata};
                        ADDR_OP2:    r_operand_2      <= {2'b00, pwdata};
                        ADDR_EN:     r_Enable         <= pwdata[1:0];
                        ADDR_WADDR:  r_write_address  <= {2'b00, pwdata};
                        ADDR_WDATA: begin
                            r_write_data <= pwdata;
                            sram_valid   <= (r_Enable == MODE_WRITE);
                        end
                        ADDR_RESULT: pslverr <= 1'b1;   // result register is read-only
                        default:     mem[paddr] <= pwdata; // memory region 0x6..0x3FF
                    endcase
                end

                default: ;
            endcase

            // Arithmetic operations: result stored at address 0x5
            if (r_Enable == MODE_ADD)
                mem[ADDR_RESULT] <= mem[r_operand_1] + mem[r_operand_2];
            else if (r_Enable == MODE_MUL)
                mem[ADDR_RESULT] <= mem[r_operand_1] * mem[r_operand_2];
        end
    end

endmodule
