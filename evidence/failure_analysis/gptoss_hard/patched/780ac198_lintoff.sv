/* verilator lint_off BLKANDNBLK */
module i2c_slave (
    input  logic       clk,     // system clock
    input  logic       rst,     // active-high synchronous reset
    input  logic       scl,     // I2C clock line (driven by the master)
    input  logic       sda_i,   // I2C data line as seen on the bus
    output logic       sda_o,   // 0 = this device pulls the data line low, 1 = released
    output logic [7:0] reg0_o,  // register 0 (read/write over I2C)
    output logic [7:0] reg1_o,  // register 1 (read/write over I2C)
    output logic [7:0] reg2_o,  // register 2 (read/write over I2C)
    output logic [7:0] reg3_o,  // register 3 (read/write over I2C)
    input  logic [7:0] reg4_i,  // register 4 (read-only over I2C)
    input  logic [7:0] reg5_i,  // register 5 (read-only over I2C)
    input  logic [7:0] reg6_i,  // register 6 (read-only over I2C)
    input  logic [7:0] reg7_i   // register 7 (read-only over I2C)
);
    // --------------------------------------------------------
    // 1.  Synchroniser + 8‑cycle debounce filter for SCL & SDA
    // --------------------------------------------------------
    logic        scl_sync0, scl_sync1;
    logic        sda_sync0, sda_sync1;
    always_ff @(posedge clk) begin
        scl_sync0 <= scl;
        scl_sync1 <= scl_sync0;
        sda_sync0 <= sda_i;
        sda_sync1 <= sda_sync0;
    end

    // 8‑sample shift registers (slightly more than the 4‑cycle limit)
    logic [7:0]  scl_sr, sda_sr;
    always_ff @(posedge clk) begin
        scl_sr <= {scl_sr[6:0], scl_sync1};
        sda_sr <= {sda_sr[6:0], sda_sync1};
    end

    // stable levels: change only after 8 equal samples
    logic        scl_filt, sda_filt;
    logic        scl_last, sda_last;
    always_ff @(posedge clk) begin
        if (rst) begin
            scl_last   <= 1'b1;
            sda_last   <= 1'b1;
            scl_filt   <= 1'b1;
            sda_filt   <= 1'b1;
        end else begin
            // SCL
            if (&scl_sr) begin
                scl_last <= 1'b1;
                scl_filt <= 1'b1;
            end else if (~|scl_sr) begin
                scl_last <= 1'b0;
                scl_filt <= 1'b0;
            end else begin
                // keep previous stable value
                scl_filt <= scl_last;
            end
            // SDA
            if (&sda_sr) begin
                sda_last <= 1'b1;
                sda_filt <= 1'b1;
            end else if (~|sda_sr) begin
                sda_last <= 1'b0;
                sda_filt <= 1'b0;
            end else begin
                sda_filt <= sda_last;
            end
        end
    end

    // Edge detection on the filtered signals
    logic scl_rise, scl_fall, sda_rise, sda_fall;
    logic scl_del, sda_del;
    always_ff @(posedge clk) begin
        scl_del <= scl_filt;
        sda_del <= sda_filt;
    end
    assign scl_rise = (scl_filt & ~scl_del);
    assign scl_fall = (~scl_filt & scl_del);
    assign sda_rise = (sda_filt & ~sda_del);
    assign sda_fall = (~sda_filt & sda_del);

    // --------------------------------------------------------
    // 2.  Start / Stop detection (using filtered levels)
    // --------------------------------------------------------
    // START: SDA falls while SCL is high
    // STOP : SDA rises while SCL is high
    logic start_cond, stop_cond;
    always_ff @(posedge clk) begin
        start_cond <= (sda_fall & scl_filt);
        stop_cond  <= (sda_rise & scl_filt);
    end

    // --------------------------------------------------------
    // 3.  Registers and pointer
    // --------------------------------------------------------
    logic [7:0] reg_mem [0:3];
    logic [7:0] ptr;                 // register pointer
    assign reg0_o = reg_mem[0];
    assign reg1_o = reg_mem[1];
    assign reg2_o = reg_mem[2];
    assign reg3_o = reg_mem[3];

    // --------------------------------------------------------
    // 4.  State machine
    // --------------------------------------------------------
    typedef enum logic [2:0] {
        ST_IDLE,          // waiting for START
        ST_ADDR,          // receiving address byte
        ST_ACK,           // driving ACK (low) for address or data
        ST_WRITE_PTR,     // receiving pointer byte (write)
        ST_WRITE_DATA,    // receiving data bytes (write)
        ST_READ_PREP,     // load data to transmit
        ST_READ_BIT,      // driving data bits
        ST_READ_ACK_WAIT  // waiting for master ACK after transmitted byte
    } state_t;

    state_t   cur_st, nxt_st;

    // Shift register for receive / transmit
    logic [7:0] shift_reg;
    logic [2:0] bit_cnt;           // counts 7..0 for bits, 0 after last bit

    // Direction flag (0 = write, 1 = read)
    logic       dir_write;         // true when write transfer

    // Flag indicating that the master addressed us correctly
    logic       addressed;

    // --------------------------------------------------------
    // 5.  Sequential logic (state & data handling)
    // --------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            cur_st      <= ST_IDLE;
            sda_o       <= 1'b1;          // released
            ptr         <= 8'd0;
            addressed   <= 1'b0;
            dir_write   <= 1'b0;
            shift_reg   <= 8'd0;
            bit_cnt     <= 3'd7;
        end else begin
            cur_st <= nxt_st;

            // default: release SDA when not actively driving
            if (cur_st != ST_ACK && cur_st != ST_READ_BIT) sda_o <= 1'b1;

            // ----------------------------------------------------
            // State specific actions
            // ----------------------------------------------------
            case (cur_st)
                ST_IDLE: begin
                    if (start_cond) begin
                        // start of a new transaction
                        addressed <= 1'b0;
                        bit_cnt   <= 3'd7;
                    end
                end
                ST_ADDR: begin
                    if (scl_rise) begin
                        // shift in address bits (MSB first)
                        shift_reg <= {shift_reg[6:0], sda_filt};
                        if (bit_cnt == 3'd0) begin
                            // full address received
                            if (shift_reg[7:1] == 7'h3C) begin
                                addressed <= 1'b1;
                                dir_write <= ~shift_reg[0]; // 0 = write, 1 = read
                            end else begin
                                addressed <= 1'b0;
                            end
                        end
                        bit_cnt <= bit_cnt - 1'b1;
                    end
                end
                ST_ACK: begin
                    // drive ACK (pull SDA low) during low phase before ACK high
                    if (scl_filt == 1'b0) sda_o <= 1'b0; // ACK low
                end
                ST_WRITE_PTR: begin
                    if (scl_rise) begin
                        shift_reg <= {shift_reg[6:0], sda_filt};
                        if (bit_cnt == 3'd0) begin
                            ptr <= {shift_reg[6:0], sda_filt}; // store pointer
                        end
                        bit_cnt <= bit_cnt - 1'b1;
                    end
                end
                ST_WRITE_DATA: begin
                    if (scl_rise) begin
                        shift_reg <= {shift_reg[6:0], sda_filt};
                        if (bit_cnt == 3'd0) begin
                            // write byte to targeted register if within 0‑3
                            case (ptr[7:0])
                                8'h00: reg_mem[0] <= {shift_reg[6:0], sda_filt};
                                8'h01: reg_mem[1] <= {shift_reg[6:0], sda_filt};
                                8'h02: reg_mem[2] <= {shift_reg[6:0], sda_filt};
                                8'h03: reg_mem[3] <= {shift_reg[6:0], sda_filt};
                                default: ; // ignored for 4‑255
                            endcase
                            ptr <= ptr + 8'd1;
                        end
                        bit_cnt <= bit_cnt - 1'b1;
                    end
                end
                ST_READ_PREP: begin
                    // load the byte to transmit according to pointer
                    case (ptr[7:0])
                        8'h00: shift_reg <= reg_mem[0];
                        8'h01: shift_reg <= reg_mem[1];
                        8'h02: shift_reg <= reg_mem[2];
                        8'h03: shift_reg <= reg_mem[3];
                        8'h04: shift_reg <= reg4_i;
                        8'h05: shift_reg <= reg5_i;
                        8'h06: shift_reg <= reg6_i;
                        8'h07: shift_reg <= reg7_i;
                        default: shift_reg <= 8'h00;
                    endcase
                    ptr <= ptr + 8'd1;
                    bit_cnt <= 3'd7;
                end
                ST_READ_BIT: begin
                    // drive data bits on SDA while SCL is low
                    if (scl_filt == 1'b0) sda_o <= shift_reg[7];
                    if (scl_rise) begin
                        shift_reg <= {shift_reg[6:0], 1'b0}; // shift left
                        bit_cnt <= bit_cnt - 1'b1;
                    end
                end
                ST_READ_ACK_WAIT: begin
                    // after 8 bits, release SDA and sample master's ACK
                    if (scl_rise) begin
                        // master pulls SDA low for ACK, releases for NACK
                        if (sda_filt == 1'b0) begin
                            // ACK received – prepare next byte
                            // keep pointer already advanced in PREP
                        end else begin
                            // NACK – go idle until next start
                        end
                    end
                end
                default: ;
            endcase

            // STOP condition forces idle (but pointer is retained)
            if (stop_cond) begin
                nxt_st <= ST_IDLE;
                sda_o  <= 1'b1;
            end
        end
    end

    // --------------------------------------------------------
    // 6.  Next‑state combinatorial logic
    // --------------------------------------------------------
    always_comb begin
        nxt_st = cur_st;
        case (cur_st)
            ST_IDLE: begin
                if (start_cond) nxt_st = ST_ADDR;
            end
            ST_ADDR: begin
                if (bit_cnt == 3'd0 && scl_rise) begin
                    if (addressed) nxt_st = ST_ACK;
                    else          nxt_st = ST_IDLE; // ignore until next START
                end
            end
            ST_ACK: begin
                // stay in ACK for one low phase, then move on after SCL goes high
                if (scl_rise) begin
                    if (addressed) begin
                        if (dir_write) nxt_st = ST_WRITE_PTR;
                        else          nxt_st = ST_READ_PREP;
                    end else begin
                        nxt_st = ST_IDLE;
                    end
                end
            end
            ST_WRITE_PTR: begin
                if (bit_cnt == 3'd0 && scl_rise) nxt_st = ST_ACK;
            end
            ST_WRITE_DATA: begin
                if (bit_cnt == 3'd0 && scl_rise) nxt_st = ST_ACK;
            end
            ST_READ_PREP: begin
                // after loading data, start sending bits
                nxt_st = ST_READ_BIT;
            end
            ST_READ_BIT: begin
                if (bit_cnt == 3'd0 && scl_rise) nxt_st = ST_READ_ACK_WAIT;
            end
            ST_READ_ACK_WAIT: begin
                if (scl_rise) begin
                    // master ACK/NACK sampled in sequential block
                    // If ACK, prepare next byte, else become idle
                    if (sda_filt == 1'b0) // ACK
                        nxt_st = ST_READ_PREP;
                    else
                        nxt_st = ST_IDLE;
                end
            end
            default: nxt_st = ST_IDLE;
        endcase
        // force idle on STOP (unless we are already releasing line)
        if (stop_cond) nxt_st = ST_IDLE;
    end

endmodule
