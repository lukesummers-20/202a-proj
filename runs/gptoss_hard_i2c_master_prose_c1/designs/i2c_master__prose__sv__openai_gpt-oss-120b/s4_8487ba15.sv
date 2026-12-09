module i2c_master (
    input  logic       clk,     // system clock
    input  logic       rst,     // active-high synchronous reset
    input  logic       cyc_i,   // bus cycle valid
    input  logic       stb_i,   // bus strobe
    input  logic       we_i,    // 1 = write, 0 = read
    input  logic [2:0] adr_i,   // register address
    input  logic [7:0] dat_i,   // write data
    output logic [7:0] dat_o,   // read data
    output logic       ack_o,   // bus acknowledge
    output logic       inta_o,  // interrupt request
    input  logic       scl_i,   // I2C clock line as seen on the bus
    output logic       scl_o,   // 0 = this device pulls the clock line low, 1 = released
    input  logic       sda_i,   // I2C data line as seen on the bus
    output logic       sda_o    // 0 = this device pulls the data line low, 1 = released
);
    // ----------------------------------------------------------------------
    // Register definitions
    // ----------------------------------------------------------------------
    logic [7:0] prer_low, prer_high;   // prescale low / high
    logic [7:0] ctr;                    // control register
    logic [7:0] txr;                    // transmit register
    logic [7:0] rxr;                    // receive register (read‑only)

    // ----------------------------------------------------------------------
    // Command register decoding
    // ----------------------------------------------------------------------
    typedef struct packed {
        logic STA;
        logic STO;
        logic RD;
        logic WR;
        logic ACK;
        logic IACK;
    } cr_t;

    cr_t    cr_reg;
    logic   cmd_pending;               // command latched on write to CR

    // ----------------------------------------------------------------------
    // Status bits
    // ----------------------------------------------------------------------
    logic tip, busy, al, iflag, rxack;

    // ----------------------------------------------------------------------
    // Clock divider (PRER + 1)
    // ----------------------------------------------------------------------
    logic [15:0] prer_val;
    logic [15:0] p_val;                 // P = PRER + 1
    assign prer_val = {prer_high, prer_low};
    assign p_val    = prer_val + 16'd1;

    logic [15:0] clk_div_cnt;
    logic        scl_int;               // internal generated SCL (0 = low, 1 = high)
    logic        scl_int_d;

    always_ff @(posedge clk) begin
        if (rst) begin
            clk_div_cnt <= 16'd0;
            scl_int     <= 1'b1;        // start high
            scl_int_d   <= 1'b1;
        end else begin
            if (clk_div_cnt == p_val-1) begin
                clk_div_cnt <= 16'd0;
                scl_int     <= ~scl_int;
            end else begin
                clk_div_cnt <= clk_div_cnt + 1;
            end
            scl_int_d <= scl_int;
        end
    end

    // Edge detection on internal SCL
    logic scl_rising, scl_falling;
    assign scl_rising  = ( scl_int && !scl_int_d );
    assign scl_falling = ( !scl_int &&  scl_int_d );

    // ----------------------------------------------------------------------
    // State machine
    // ----------------------------------------------------------------------
    typedef enum logic [2:0] {
        SM_IDLE,
        SM_START,
        SM_BIT,
        SM_ACK_READ,   // master receives ACK after a write
        SM_ACK_WRITE, // master sends ACK/NACK after a read
        SM_STOP,
        SM_ARB_LOST
    } sm_e;

    sm_e    sm_state, sm_next;

    // Bit handling
    logic [2:0]  bit_cnt;          // 0‑7
    logic [7:0]  shift_reg;       // TX/RX shift register
    logic        tx_active, rx_active; // direction flags

    // ----------------------------------------------------------------------
    // Bus interface (register read/write)
    // ----------------------------------------------------------------------
    logic ack_reg;
    logic [7:0] dat_reg;

    // Acknowledge generation (one cycle per access)
    always_ff @(posedge clk) begin
        if (rst)          ack_reg <= 1'b0;
        else if (cyc_i && stb_i && !ack_reg) ack_reg <= 1'b1;
        else                                     ack_reg <= 1'b0;
    end
    assign ack_o = ack_reg;

    // Read data multiplexing
    logic [7:0] sr_val;
    assign sr_val = {rxack, busy, al, 3'b000, tip, iflag};

    always_ff @(posedge clk) begin
        if (rst) begin
            dat_reg <= 8'h00;
        end else if (cyc_i && stb_i && !we_i) begin
            unique case (adr_i)
                3'd0: dat_reg <= prer_low;
                3'd1: dat_reg <= prer_high;
                3'd2: dat_reg <= ctr;
                3'd3: dat_reg <= rxr;
                3'd4: dat_reg <= sr_val;
                default: dat_reg <= 8'h00;
            endcase
        end
    end
    assign dat_o = dat_reg;

    // Write side (registers + command)
    always_ff @(posedge clk) begin
        if (rst) begin
            prer_low    <= 8'hFF;
            prer_high   <= 8'hFF;
            ctr         <= 8'h00;
            txr         <= 8'h00;
            cr_reg      <= '{default:0};
            cmd_pending <= 1'b0;
        end else if (cyc_i && stb_i && we_i) begin
            unique case (adr_i)
                3'd0: prer_low  <= dat_i;
                3'd1: prer_high <= dat_i;
                3'd2: ctr       <= dat_i & 8'hC0; // only EN (7) and IEN (6) are writable
                3'd3: txr       <= dat_i;
                3'd4: begin
                    cr_reg.STA   <= dat_i[7];
                    cr_reg.STO   <= dat_i[6];
                    cr_reg.RD    <= dat_i[5];
                    cr_reg.WR    <= dat_i[4];
                    cr_reg.ACK   <= dat_i[3];
                    cr_reg.IACK  <= dat_i[0];
                    // IACK clears IF
                    if (dat_i[0]) iflag <= 1'b0;
                    // Command is accepted only when core enabled
                    if (ctr[7]) begin
                        cmd_pending <= 1'b1;
                    end
                end
                default: ;
            endcase
        end
    end

    // ----------------------------------------------------------------------
    // State machine sequential logic
    // ----------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            sm_state    <= SM_IDLE;
            tip         <= 1'b0;
            busy        <= 1'b0;
            al          <= 1'b0;
            iflag       <= 1'b0;
            rxack       <= 1'b0;
            tx_active   <= 1'b0;
            rx_active   <= 1'b0;
            bit_cnt     <= 3'd0;
            shift_reg   <= 8'd0;
        end else begin
            // default next state
            sm_next = sm_state;

            case (sm_state)
                SM_IDLE: begin
                    if (cmd_pending && ctr[7]) begin
                        // start a new transaction
                        cmd_pending <= 1'b0;
                        // common actions
                        busy   <= 1'b1;
                        if (cr_reg.STA) al <= 1'b0;          // clear AL on a new start
                        if (cr_reg.RD | cr_reg.WR) tip <= 1'b1;

                        if (cr_reg.STA) begin
                            sm_next = SM_START;
                        end else if (cr_reg.WR) begin
                            tx_active <= 1'b1;
                            rx_active <= 1'b0;
                            shift_reg <= txr;
                            bit_cnt   <= 3'd7;
                            sm_next   = SM_BIT;
                        end else if (cr_reg.RD) begin
                            tx_active <= 1'b0;
                            rx_active <= 1'b1;
                            shift_reg <= 8'd0;
                            bit_cnt   <= 3'd7;
                            sm_next   = SM_BIT;
                        end else if (cr_reg.STO) begin
                            sm_next = SM_STOP;
                        end else begin
                            // nothing to do
                            sm_next = SM_IDLE;
                            busy   <= 1'b0;
                            tip    <= 1'b0;
                        end
                    end
                end

                SM_START: begin
                    // Generate START while SCL is high; wait for falling edge to begin data
                    if (scl_falling) begin
                        if (cr_reg.WR) begin
                            tx_active <= 1'b1;
                            rx_active <= 1'b0;
                            shift_reg <= txr;
                            bit_cnt   <= 3'd7;
                            sm_next   = SM_BIT;
                        end else if (cr_reg.RD) begin
                            tx_active <= 1'b0;
                            rx_active <= 1'b1;
                            shift_reg <= 8'd0;
                            bit_cnt   <= 3'd7;
                            sm_next   = SM_BIT;
                        end else if (cr_reg.STO) begin
                            sm_next = SM_STOP;
                        end else begin
                            // only START without data -> idle
                            sm_next = SM_IDLE;
                            busy    <= 1'b0;
                            tip     <= 1'b0;
                        end
                    end
                end

                SM_BIT: begin
                    // Bit transmission/reception occurs on SCL edges
                    if (scl_rising) begin
                        // Sample data (receive) on rising edge
                        if (rx_active) shift_reg[bit_cnt] <= sda_i;

                        if (bit_cnt == 3'd0) begin
                            // Completed 8 bits
                            if (tx_active) sm_next <= SM_ACK_READ;
                            else           sm_next <= SM_ACK_WRITE;
                        end else begin
                            bit_cnt <= bit_cnt - 1;
                        end
                    end

                    // Arbitration check: when we are sending a '1' (released) and bus is low while SCL high
                    if (scl_int && tx_active && shift_reg[bit_cnt] && (sda_i == 1'b0)) begin
                        al    <= 1'b1;
                        iflag <= 1'b1;
                        sm_next = SM_ARB_LOST;
                    end
                end

                SM_ACK_READ: begin
                    // Master releases SDA, reads ACK from slave
                    if (scl_rising) begin
                        rxack <= ~sda_i;          // 0 = slave pulled low (ACK)
                        iflag <= 1'b1;
                        // Command may also require STOP
                        if (cr_reg.STO) sm_next <= SM_STOP;
                        else begin
                            sm_next <= SM_IDLE;
                            tip    <= 1'b0;
                            busy   <= 1'b0;
                        end
                        tx_active <= 1'b0;
                    end
                end

                SM_ACK_WRITE: begin
                    // Master sends ACK/NACK after a read
                    if (scl_rising) begin
                        rxr   <= shift_reg;        // store received byte
                        iflag <= 1'b1;
                        if (cr_reg.STO) sm_next <= SM_STOP;
                        else begin
                            sm_next <= SM_IDLE;
                            tip    <= 1'b0;
                            busy   <= 1'b0;
                        end
                        rx_active <= 1'b0;
                    end
                end

                SM_STOP: begin
                    // Generate STOP while SCL high; after a rising edge we finish
                    if (scl_rising) begin
                        sm_next <= SM_IDLE;
                        busy    <= 1'b0;
                        tip     <= 1'b0;
                        // IF already set by previous step; ensure it is set
                        iflag   <= 1'b1;
                    end
                end

                SM_ARB_LOST: begin
                    // Release bus; next cycle go idle
                    sm_next <= SM_IDLE;
                end

                default: sm_next <= SM_IDLE;
            endcase

            sm_state <= sm_next;
        end
    end

    // ----------------------------------------------------------------------
    // Output drivers (open‑drain)
    // ----------------------------------------------------------------------
    // SCL driver
    logic scl_o_int;
    always_comb begin
        unique case (sm_state)
            SM_START,
            SM_STOP,
            SM_IDLE:   scl_o_int = 1'b1;                     // released (high)
            default:   scl_o_int = scl_int ? 1'b1 : 1'b0;   // clock generation
        endcase
    end
    assign scl_o = scl_o_int;

    // SDA driver
    logic sda_o_int;
    always_comb begin
        sda_o_int = 1'b1; // default released
        unique case (sm_state)
            SM_START:   sda_o_int = 1'b0;                     // START condition (pull low)
            SM_BIT: begin
                if (tx_active) begin
                    // Drive current transmit bit
                    sda_o_int = shift_reg[bit_cnt] ? 1'b1 : 1'b0;
                end else if (rx_active) begin
                    sda_o_int = 1'b1;                        // Release for reception
                end
            end
            SM_ACK_READ:  sda_o_int = 1'b1;                  // Release to read ACK
            SM_ACK_WRITE: begin
                // Send ACK/NACK after read (ACK bit from command)
                sda_o_int = cr_reg.ACK ? 1'b1 : 1'b0;        // 0 = ACK (pull low), 1 = NACK (release)
            end
            SM_STOP:   sda_o_int = 1'b1;                     // Release for STOP
            default:   sda_o_int = 1'b1;
        endcase
    end
    assign sda_o = sda_o_int;

    // ----------------------------------------------------------------------
    // Interrupt output
    // ----------------------------------------------------------------------
    assign inta_o = (iflag && ctr[6]);

endmodule
