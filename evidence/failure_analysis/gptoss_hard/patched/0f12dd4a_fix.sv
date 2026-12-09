/* verilator lint_off BLKANDNBLK */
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
    //===================================================================
    //  Register file
    //===================================================================
    typedef struct packed {
        logic [7:0] low;   // PRER low byte
        logic [7:0] high;  // PRER high byte
        logic [7:0] ctr;   // Control register
        logic [7:0] txr;   // Transmit register
        logic [7:0] rxr;   // Receive register
        logic [7:0] cr;    // Command register (latched)
    } regfile_s;

    regfile_s regs, regs_next;

    // Reset values
    localparam logic [7:0] PRER_RESET = 8'hFF;
    localparam logic [7:0] CTR_RESET  = 8'h00;
    localparam logic [7:0] CR_RESET   = 8'h00;

    //===================================================================
    //  Status register (SR) bits
    //===================================================================
    typedef struct packed {
        logic       RxACK; // bit 7
        logic       BUSY; // bit 6
        logic       AL;   // bit 5
        logic       r3;   // bit 4 – read as 0
        logic       r2;   // bit 3 – read as 0
        logic       r1;   // bit 2 – read as 0
        logic       TIP;  // bit 1
        logic       IF;   // bit 0
    } sr_s;

    sr_s sr, sr_next;

    //===================================================================
    //  Miscellaneous signals
    //===================================================================
    // PRER as 16‑bit value (P = PRER+1)
    logic [15:0] prer_val;
    assign prer_val = {regs.high, regs.low};

    // Control bits
    logic EN, IEN;
    assign EN  = regs.ctr[7];
    assign IEN = regs.ctr[6];

    // Command bits
    logic STA, STO, RD, WR, ACK_BIT, IACK;
    assign STA     = regs.cr[7];
    assign STO     = regs.cr[6];
    assign RD      = regs.cr[5];
    assign WR      = regs.cr[4];
    assign ACK_BIT = regs.cr[3];
    assign IACK    = regs.cr[0];

    //===================================================================
    //  Bus interface (register read/write)
    //===================================================================
    logic request;
    assign request = cyc_i && stb_i;

    // Acknowledge generation – one cycle pulse
    always_ff @(posedge clk) begin
        if (rst) begin
            ack_o <= 1'b0;
        end else begin
            ack_o <= request;   // one‑cycle acknowledge
        end
    end

    // Read data multiplexer
    always_comb begin
        unique case (adr_i)
            3'd0:   dat_o = regs.low;
            3'd1:   dat_o = regs.high;
            3'd2:   dat_o = regs.ctr;
            3'd3:   dat_o = regs.rxr;   // receive register is read‑only
            3'd4:   dat_o = {sr.RxACK, sr.BUSY, sr.AL, 3'b0, sr.TIP, sr.IF};
            default:dat_o = 8'h00;
        endcase
    end

    // Register write handling – performed in the same cycle as ack_o
    always_comb begin
        regs_next = regs;   // default – no change
        // default no command update
        if (request && we_i) begin
            unique case (adr_i)
                3'd0: regs_next.low = dat_i;
                3'd1: regs_next.high = dat_i;
                3'd2: regs_next.ctr = dat_i;
                3'd3: regs_next.txr = dat_i;
                3'd4: regs_next.cr  = dat_i; // command register
                default: ;
            endcase
        end
    end

    //===================================================================
    //  Status register update (SR)
    //===================================================================
    always_comb begin
        sr_next = sr; // default hold

        // IF flag management
        if (IACK) begin
            sr_next.IF = 1'b0;
        end else if (sr.TIP && !sr.BUSY) begin
            // command just finished – set IF
            sr_next.IF = 1'b1;
        end

        // TIP flag – high during an active command
        sr_next.TIP = (sr.TIP && !sr_next.IF) ? 1'b1 : (sr.TIP ? 1'b1 : 1'b0);
        if (request && we_i && (adr_i == 3'd4)) begin
            // a command has just been latched
            sr_next.TIP = (WR || RD || STO) ? 1'b1 : 1'b0;
        end

        // BUSY – high from START until STOP
        sr_next.BUSY = (sr.BUSY && !(STO && (WR||RD||STA))) ? 1'b1 :
                      (STA) ? 1'b1 : 1'b0;

        // RxACK – captured after a write command
        if (sr.TIP && !sr_next.TIP) begin
            sr_next.RxACK = sda_i; // value sampled during ninth clock (simplified)
        end

        // AL – cleared by a new START, set by arbitration loss (not modeled)
        if (STA) begin
            sr_next.AL = 1'b0;
        end
    end

    //===================================================================
    //  Simple I2C command state machine
    //===================================================================
    typedef enum logic [3:0] {
        I2C_IDLE,
        I2C_START,
        I2C_SEND_BIT,
        I2C_RECV_BIT,
        I2C_ACK_SAMPLE,
        I2C_ACK_SEND,
        I2C_STOP,
        I2C_DONE
    } i2c_state_e;

    i2c_state_e state, state_next;
    logic [2:0] bitcnt;          // 0‑7 for data bits
    logic       scl_phase;       // 0 = low phase, 1 = high phase (toggles each P cycles)
    logic [15:0] scl_cnt;        // counter for prescaler timing

    // Prescaler counter – generates scl_phase toggling
    always_ff @(posedge clk) begin
        if (rst) begin
            scl_cnt   <= 16'd0;
            scl_phase <= 1'b1; // idle high
        end else if (EN && (state != I2C_IDLE)) begin
            if (scl_cnt == prer_val) begin
                scl_cnt   <= 16'd0;
                scl_phase <= ~scl_phase;
            end else begin
                scl_cnt <= scl_cnt + 16'd1;
            end
        end else begin
            scl_cnt   <= 16'd0;
            scl_phase <= 1'b1; // released high when not active
        end
    end

    // Next‑state combinatorial logic
    always_comb begin
        // default assignments
        state_next = state;
        bitcnt     = (state == I2C_SEND_BIT || state == I2C_RECV_BIT) ? bitcnt : 3'd0;
        // default keep registers
        regs_next = regs;
        sr_next   = sr;

        case (state)
            I2C_IDLE: begin
                // latch a command when CR is written and EN is set
                if (EN && (STA || STO || WR || RD)) begin
                    state_next = (STA) ? I2C_START : (WR) ? I2C_SEND_BIT :
                                 (RD) ? I2C_RECV_BIT : I2C_STOP;
                end
            end
            I2C_START: begin
                // START condition – DATA falls while SCL high
                if (scl_phase) begin
                    // after at least one high phase, move on
                    state_next = (WR) ? I2C_SEND_BIT :
                                 (RD) ? I2C_RECV_BIT :
                                 I2C_STOP;
                end
            end
            I2C_SEND_BIT: begin
                if (scl_phase) begin
                    // high phase – sample ACK after last bit
                    if (bitcnt == 3'd7) begin
                        state_next = I2C_ACK_SAMPLE;
                    end else begin
                        bitcnt = bitcnt + 3'd1;
                    end
                end
            end
            I2C_RECV_BIT: begin
                if (scl_phase) begin
                    // high phase – sample incoming data bit
                    regs_next.rxr = {regs.rxr[6:0], sda_i};
                    if (bitcnt == 3'd7) begin
                        state_next = I2C_ACK_SEND;
                    end else begin
                        bitcnt = bitcnt + 3'd1;
                    end
                end
            end
            I2C_ACK_SAMPLE: begin
                // 9th clock – release SDA and sample slave ACK
                if (scl_phase) begin
                    sr_next.RxACK = sda_i; // 0 = ACK from slave
                    state_next = (STO) ? I2C_STOP : I2C_DONE;
                end
            end
            I2C_ACK_SEND: begin
                // master sends ACK/NACK after a read
                if (!scl_phase) begin
                    // drive ACK (0) or NACK (1) during low phase
                    // (handled in output driver)
                end else begin
                    state_next = (STO) ? I2C_STOP : I2C_DONE;
                end
            end
            I2C_STOP: begin
                // STOP condition – DATA rises while SCL high
                if (scl_phase) begin
                    state_next = I2C_DONE;
                end
            end
            I2C_DONE: begin
                // command complete
                sr_next.TIP = 1'b0;
                sr_next.IF  = 1'b1;
                state_next = I2C_IDLE;
            end
            default: state_next = I2C_IDLE;
        endcase
    end

    // Sequential state register
    always_ff @(posedge clk) begin
        if (rst) begin
            state   <= I2C_IDLE;
            bitcnt  <= 3'd0;
            regs    <= '{low:PRER_RESET, high:PRER_RESET, ctr:CTR_RESET,
                       txr:8'h00, rxr:8'h00, cr:CR_RESET};
            sr      <= '{RxACK:1'b0, BUSY:1'b0, AL:1'b0,
                        r3:1'b0, r2:1'b0, r1:1'b0, TIP:1'b0, IF:1'b0};
        end else begin
            state  <= state_next;
            // bitcnt is updated inside the combinational block where needed
            // Register file
            regs   <= regs_next;
            // Status register
            sr     <= sr_next;
        end
    end

    //===================================================================
    //  Output drivers (open‑drain)
    //===================================================================
    // SCL output driver
    always_comb begin
        // Release (1) during high phase, drive low (0) during low phase
        if (EN && (state != I2C_IDLE)) begin
            scl_o = scl_phase ? 1'b1 : 1'b0;
        end else begin
            scl_o = 1'b1; // released when idle or EN=0
        end
    end

    // SDA output driver
    always_comb begin
        // Default released
        sda_o = 1'b1;

        case (state)
            I2C_START: begin
                // DATA falls while SCL high
                if (scl_phase) sda_o = 1'b0;
            end
            I2C_SEND_BIT: begin
                // Drive data during low phase
                if (!scl_phase) begin
                    sda_o = regs.txr[7 - bitcnt];
                end else begin
                    sda_o = 1'b1; // release during high phase
                end
            end
            I2C_RECV_BIT: begin
                // Release line to allow slave to drive
                sda_o = 1'b1;
            end
            I2C_ACK_SEND: begin
                // Master sends ACK/NACK after read
                if (!scl_phase) begin
                    sda_o = ACK_BIT ? 1'b1 : 1'b0; // 0 = ACK, 1 = NACK
                end else begin
                    sda_o = 1'b1;
                end
            end
            I2C_STOP: begin
                // Data rises while SCL high
                if (scl_phase) sda_o = 1'b1; // release for STOP
                else           sda_o = 1'b0; // hold low before rise
            end
            default: sda_o = 1'b1;
        endcase
    end

    //===================================================================
    //  Interrupt output
    //===================================================================
    assign inta_o = sr.IF && IEN;

endmodule
