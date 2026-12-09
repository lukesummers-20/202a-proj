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
    // -------------------------------------------------------------
    // Register block
    // -------------------------------------------------------------
    typedef enum logic [3:0] {
        S_IDLE,
        S_START,
        S_TX_BIT,
        S_TX_ACK,
        S_RX_BIT,
        S_RX_ACK,
        S_STOP,
        S_DONE
    } state_t;

    //----------------------------
    // Registers
    //----------------------------
    logic [15:0] prer;          // prescale (reset = 0xFFFF)
    logic [7:0]  ctr;           // control register
    logic [7:0]  txr;           // transmit register
    logic [7:0]  rxr;           // receive register
    logic [7:0]  cr_reg;        // command register (latched)
    logic        cr_new;       // new command pending

    //----------------------------
    // Status bits
    //----------------------------
    logic        rxack_bit;    // SR[7]  – acknowledge from slave
    logic        busy_bit;     // SR[6]  – bus busy
    logic        al_bit;       // SR[5]  – arbitration lost
    logic        tip_bit;      // SR[1]  – transfer in progress
    logic        if_bit;       // SR[0]  – interrupt flag

    //----------------------------
    // Bus interface (single‑cycle acknowledge)
    //----------------------------
    logic bus_req;
    always_ff @(posedge clk) begin
        if (rst) begin
            bus_req <= 1'b0;
            ack_o   <= 1'b0;
            dat_o   <= 8'h00;
        end else begin
            if (bus_req) begin
                ack_o   <= 1'b1;      // acknowledge one cycle
                bus_req <= 1'b0;
            end else if (cyc_i && stb_i) begin
                bus_req <= 1'b1;      // capture request
                // read side – combinatorial data for the ack cycle
                if (!we_i) begin
                    case (adr_i)
                        3'd0: dat_o <= prer[7:0];
                        3'd1: dat_o <= prer[15:8];
                        3'd2: dat_o <= ctr;
                        3'd3: dat_o <= rxr;
                        3'd4: dat_o <= {rxack_bit, busy_bit, al_bit, 1'b0,
                                       tip_bit, 3'b000, if_bit};
                        default: dat_o <= 8'h00;
                    endcase
                end
            end else begin
                ack_o <= 1'b0;
            end
        end
    end

    //----------------------------
    // Register read/write handling
    //----------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            prer      <= 16'hFFFF;
            ctr       <= 8'h00;
            txr       <= 8'h00;
            rxr       <= 8'h00;
            cr_reg    <= 8'h00;
            cr_new    <= 1'b0;
            // status bits
            rxack_bit <= 1'b0;
            tip_bit   <= 1'b0;
            if_bit    <= 1'b0;
            al_bit    <= 1'b0;
            busy_bit  <= 1'b0;
        end else begin
            // write side (only when the host requests a write)
            if (bus_req && we_i) begin
                case (adr_i)
                    3'd0: prer[7:0]   <= dat_i;
                    3'd1: prer[15:8]  <= dat_i;
                    3'd2: begin
                              ctr[7] <= dat_i[7]; // EN
                              ctr[6] <= dat_i[6]; // IEN
                          end
                    3'd3: txr <= dat_i;
                    3'd4: begin
                              // command register
                              if (ctr[7]) begin               // EN must be set
                                  cr_reg <= dat_i;
                                  cr_new <= 1'b1;            // flag a new command
                              end
                              // IACK clears the interrupt flag
                              if (dat_i[0]) if_bit <= 1'b0;
                          end
                    default: ; // unused addresses – ignore
                endcase
            end

            // clear command latch once it has been taken by FSM
            if (tip_bit == 1'b0) cr_new <= 1'b0;
        end
    end

    // -------------------------------------------------------------
    // I2C timing generation (derived from PRER)
    // -------------------------------------------------------------
    logic [15:0] p_val;      // P = PRER + 1
    assign p_val = prer + 16'd1;

    // Phase counter: counts low and high phases.
    // scl_low = 1 when we drive SCL low, 0 when released.
    logic        scl_low;
    logic [15:0] phase_cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_low    <= 1'b0;
            phase_cnt  <= 16'd0;
        end else begin
            if (state == S_IDLE) begin
                // idle – keep bus released
                scl_low   <= 1'b0;
                phase_cnt <= 16'd0;
            end else begin
                if (scl_low) begin
                    // low phase – count fixed P cycles
                    if (phase_cnt == p_val-1) begin
                        phase_cnt <= 16'd0;
                        scl_low   <= 1'b0; // release for high phase
                    end else begin
                        phase_cnt <= phase_cnt + 1;
                    end
                end else begin
                    // high phase – wait for external SCL release if stretched
                    if (scl_i) begin
                        if (phase_cnt == p_val-1) begin
                            phase_cnt <= 16'd0;
                            scl_low   <= 1'b1; // drive low for next low phase
                        end else begin
                            phase_cnt <= phase_cnt + 1;
                        end
                    end else begin
                        // clock stretching – hold in high phase without counting
                        phase_cnt <= phase_cnt;
                    end
                end
            end
        end
    end

    // drive the physical SCL line
    assign scl_o = scl_low ? 1'b0 : 1'b1;

    // -------------------------------------------------------------
    // Main I2C state machine
    // -------------------------------------------------------------
    state_t state, next_state;
    logic [2:0] bit_cnt;          // counts bits 7 downto 0
    logic [7:0] shift_reg;       // holds byte being transmitted / received
    logic       sta_cmd, sto_cmd, rd_cmd, wr_cmd, ack_cmd, iack_cmd;

    // decode command register when a new command appears
    always_comb begin
        sta_cmd = cr_reg[7];
        sto_cmd = cr_reg[6];
        rd_cmd  = cr_reg[5];
        wr_cmd  = cr_reg[4];
        ack_cmd = cr_reg[3];
        iack_cmd= cr_reg[0];
    end

    // state transition
    always_ff @(posedge clk) begin
        if (rst) begin
            state     <= S_IDLE;
            bit_cnt   <= 3'd0;
            shift_reg <= 8'd0;
            tip_bit   <= 1'b0;
            if_bit    <= 1'b0;
            al_bit    <= 1'b0;
            busy_bit  <= 1'b0;
            rxack_bit <= 1'b0;
            rxr       <= 8'd0;
        end else begin
            state <= next_state;

            // arbitration lost detection – only when we intend to send a '1'
            if ((state == S_TX_BIT || state == S_RX_ACK) && scl_i && (sda_o == 1'b1) && (sda_i == 1'b0)) begin
                al_bit    <= 1'b1;
                if_bit    <= 1'b1;
                tip_bit   <= 1'b0;
                busy_bit  <= 1'b0;
                // abort current command
                next_state <= S_IDLE;
            end

            // manage counters and shift register
            case (state)
                S_START: begin
                    // hold SDA low for at least one full high phase (already ensured by timing)
                    // nothing else
                end
                S_TX_BIT: begin
                    if (!scl_low && (phase_cnt == p_val-1)) begin
                        // complete low phase – shift to next bit
                        shift_reg <= {shift_reg[6:0], 1'b0};
                        if (bit_cnt == 3'd0) begin
                            // all bits transmitted
                            bit_cnt <= 3'd0;
                        end else begin
                            bit_cnt <= bit_cnt - 1'b1;
                        end
                    end
                end
                S_TX_ACK: begin
                    // capture ACK from slave on the high phase
                    if (!scl_low && (phase_cnt == p_val-1)) begin
                        rxack_bit <= ~sda_i; // RxACK = 0 when slave ACKs (line low)
                    end
                end
                S_RX_BIT: begin
                    if (!scl_low && (phase_cnt == p_val-1)) begin
                        // sample data bit on high phase
                        shift_reg <= {shift_reg[6:0], sda_i};
                        if (bit_cnt == 3'd0) begin
                            // all bits received
                            bit_cnt <= 3'd0;
                        end else begin
                            bit_cnt <= bit_cnt - 1'b1;
                        end
                    end
                end
                S_RX_ACK: begin
                    // nothing to sample – just drive ACK/NACK in next state
                end
                S_STOP: begin
                    // nothing specific – wait for timing to finish
                end
                S_DONE: begin
                    // command finished – update status bits
                    tip_bit   <= 1'b0;
                    if_bit    <= 1'b1;
                    // BUSY remains until a STOP condition is observed on the bus
                    // (handled in STOP state)
                end
                default: ;
            endcase
        end
    end

    // next state logic (combinational)
    always_comb begin
        next_state = state;
        case (state)
            S_IDLE: begin
                if (cr_new && !tip_bit && ctr[7]) begin        // EN and new command
                    // capture command details
                    // start condition required for any command that sets STA
                    if (sta_cmd) begin
                        next_state = S_START;
                    end else if (wr_cmd) begin
                        next_state = S_TX_BIT;
                    end else if (rd_cmd) begin
                        next_state = S_RX_BIT;
                    end else if (sto_cmd) begin
                        next_state = S_STOP;
                    end else begin
                        next_state = S_DONE;
                    end
                    tip_bit   = 1'b1;
                    busy_bit = 1'b1; // a command implies bus activity
                end
            end
            S_START: begin
                // after a full high phase (phase_cnt reaches p_val-1) we move on
                if (!scl_low && (phase_cnt == p_val-1)) begin
                    if (wr_cmd)   next_state = S_TX_BIT;
                    else if (rd_cmd) next_state = S_RX_BIT;
                    else if (sto_cmd) next_state = S_STOP;
                    else next_state = S_DONE;
                    // load transmitter / receiver registers
                    shift_reg = txr;
                    bit_cnt   = 3'd7;
                end
            end
            S_TX_BIT: begin
                if (!scl_low && (phase_cnt == p_val-1) && (bit_cnt == 3'd0)) begin
                    next_state = S_TX_ACK; // after last data bit, go to ACK
                end
            end
            S_TX_ACK: begin
                if (!scl_low && (phase_cnt == p_val-1)) begin
                    // after ACK bit captured, decide next step
                    if (sto_cmd) next_state = S_STOP;
                    else next_state = S_DONE;
                end
            end
            S_RX_BIT: begin
                if (!scl_low && (phase_cnt == p_val-1) && (bit_cnt == 3'd0)) begin
                    next_state = S_RX_ACK;
                    // store received byte
                    rxr = shift_reg;
                end
            end
            S_RX_ACK: begin
                // drive ACK/NACK during the ninth clock (low phase)
                if (!scl_low && (phase_cnt == p_val-1)) begin
                    if (sto_cmd) next_state = S_STOP;
                    else next_state = S_DONE;
                end
            end
            S_STOP: begin
                // STOP condition generated while SCL high; after one high phase we are done
                if (!scl_low && (phase_cnt == p_val-1)) begin
                    next_state = S_DONE;
                    busy_bit  = 1'b0; // bus released
                end
            end
            S_DONE: begin
                // single‑cycle state – return to idle next cycle
                next_state = S_IDLE;
            end
            default: next_state = S_IDLE;
        endcase
    end

    // -------------------------------------------------------------
    // SDA driver – depends on current state and sub‑phase
    // -------------------------------------------------------------
    // default: release line
    assign sda_o = 1'b1;

    // combinational driver for SDA
    always_comb begin
        // default release
        sda_o = 1'b1;
        case (state)
            S_START: begin
                // generate START: SDA low while SCL high
                if (!scl_low) sda_o = 1'b0;
            end
            S_TX_BIT: begin
                // drive data during low phase
                if (scl_low) begin
                    sda_o = shift_reg[7]; // MSB first
                end else begin
                    sda_o = 1'b1; // release during high phase
                end
            end
            S_TX_ACK: begin
                // ninth clock – release SDA, sample ACK in high phase
                if (scl_low) begin
                    sda_o = 1'b1; // release (master sends '1')
                end else begin
                    sda_o = 1'b1; // keep released
                end
            end
            S_RX_BIT: begin
                // master releases line during low phase to let slave drive
                sda_o = 1'b1;
            end
            S_RX_ACK: begin
                // master sends ACK/NACK after receiving a byte
                if (scl_low) begin
                    // ACK bit value = 0 -> pull low (ack_cmd==0); 1 -> release
                    sda_o = ack_cmd ? 1'b1 : 1'b0;
                end else begin
                    sda_o = 1'b1; // release during high phase
                end
            end
            S_STOP: begin
                // generate STOP: SDA released while SCL high
                if (!scl_low) sda_o = 1'b1;
            end
            default: sda_o = 1'b1;
        endcase
    end

    // -------------------------------------------------------------
    // Interrupt output (IF && IEN)
    // -------------------------------------------------------------
    assign inta_o = (if_bit && ctr[6]) ? 1'b1 : 1'b0;

endmodule
