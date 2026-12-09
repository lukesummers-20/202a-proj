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
    // ------------------------------------------------------------
    //  Glitch‑filtering for SCL and SDA (ignore ≤4 clk cycles spikes)
    // ------------------------------------------------------------
    logic [2:0] scl_sync, sda_sync;
    logic       filtered_scl, filtered_sda;
    logic [2:0] scl_cnt,  sda_cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_sync      <= 3'b111;
            sda_sync      <= 3'b111;
            filtered_scl  <= 1'b1;
            filtered_sda  <= 1'b1;
            scl_cnt       <= 3'd0;
            sda_cnt       <= 3'd0;
        end else begin
            // shift in raw samples
            scl_sync <= {scl_sync[1:0], scl};
            sda_sync <= {sda_sync[1:0], sda_i};

            // SCL filter
            if (scl_sync[2] != filtered_scl) begin
                if (scl_cnt == 3'd3) begin
                    filtered_scl <= scl_sync[2];
                    scl_cnt      <= 3'd0;
                end else begin
                    scl_cnt <= scl_cnt + 3'd1;
                end
            end else begin
                scl_cnt <= 3'd0;
            end

            // SDA filter
            if (sda_sync[2] != filtered_sda) begin
                if (sda_cnt == 3'd3) begin
                    filtered_sda <= sda_sync[2];
                    sda_cnt      <= 3'd0;
                end else begin
                    sda_cnt <= sda_cnt + 3'd1;
                end
            end else begin
                sda_cnt <= 3'd0;
            end
        end
    end

    // ------------------------------------------------------------
    //  Edge detection
    // ------------------------------------------------------------
    logic       scl_prev, sda_prev;
    logic       scl_rise, scl_fall;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_prev <= 1'b1;
            sda_prev <= 1'b1;
            scl_rise <= 1'b0;
            scl_fall <= 1'b0;
        end else begin
            scl_rise <= ( filtered_scl && !scl_prev );
            scl_fall <= (!filtered_scl &&  scl_prev );
            scl_prev <= filtered_scl;
            sda_prev <= filtered_sda;
        end
    end

    // ------------------------------------------------------------
    //  START / STOP detection (must be when SCL is high)
    // ------------------------------------------------------------
    logic start_det, stop_det;

    assign start_det = ( filtered_scl && sda_prev && !filtered_sda );
    assign stop_det  = ( filtered_scl && !sda_prev &&  filtered_sda );

    // ------------------------------------------------------------
    //  State machine definition
    // ------------------------------------------------------------
    typedef enum logic [3:0] {
        ST_IDLE,
        ST_ADDR,          // receiving address byte
        ST_ACK_ADDR,      // acknowledge address
        ST_RECV_PTR,      // receive register pointer
        ST_ACK_PTR,       // acknowledge pointer
        ST_WRITE,         // receive data byte (write)
        ST_ACK_WRITE,     // acknowledge data byte
        ST_READ,          // transmit data byte (read)
        ST_WAIT_MASTER_ACK // waiting for master's ACK/NACK after a read byte
    } state_t;

    state_t state, next_state;

    // ------------------------------------------------------------
    //  Registers and helper signals
    // ------------------------------------------------------------
    logic [7:0] rx_shift;      // shift register for received byte
    logic [7:0] tx_shift;      // shift register for transmitted byte
    logic [2:0] bit_cnt;       // 0..7
    logic [7:0] reg_ptr;       // register pointer
    logic       addr_match;    // 1 when address matches 0x3C
    logic       rw_bit;        // R/W bit from address byte (1 = read)

    // ------------------------------------------------------------
    //  Helper function to read a register (including read‑only inputs)
    // ------------------------------------------------------------
    function automatic logic [7:0] read_reg (input logic [7:0] a);
        case (a)
            8'd0:   read_reg = reg0_o;
            8'd1:   read_reg = reg1_o;
            8'd2:   read_reg = reg2_o;
            8'd3:   read_reg = reg3_o;
            8'd4:   read_reg = reg4_i;
            8'd5:   read_reg = reg5_i;
            8'd6:   read_reg = reg6_i;
            8'd7:   read_reg = reg7_i;
            default:read_reg = 8'h00;
        endcase
    endfunction

    // ------------------------------------------------------------
    //  Sequential state and data handling
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            state      <= ST_IDLE;
            sda_o      <= 1'b1;          // release bus after reset
            reg_ptr    <= 8'd0;
            bit_cnt    <= 3'd7;
            rx_shift   <= 8'd0;
            tx_shift   <= 8'd0;
            addr_match <= 1'b0;
            rw_bit     <= 1'b0;
            // registers 0‑3 retain undefined values after reset
        end else begin
            // Default: keep line released; combinational block will override
            sda_o <= 1'b1;

            // START overrides everything
            if (start_det) begin
                state   <= ST_ADDR;
                bit_cnt <= 3'd7;
                rx_shift<= 8'd0;
            end else if (stop_det) begin
                state <= ST_IDLE;               // go idle on STOP
            end else begin
                case (state)
                    ST_ADDR: begin
                        if (scl_rise) begin
                            rx_shift[bit_cnt] <= filtered_sda;
                            if (bit_cnt == 0) begin
                                // address byte complete
                                addr_match <= (rx_shift[7:1] == 7'h3C);
                                rw_bit     <= rx_shift[0];
                                state      <= ST_ACK_ADDR;
                            end else begin
                                bit_cnt <= bit_cnt - 3'd1;
                            end
                        end
                    end
                    ST_ACK_ADDR: begin
                        // drive ACK low when address matches (handled in combinational)
                        if (scl_rise) begin
                            if (addr_match) begin
                                if (rw_bit) begin
                                    // read transfer – preload first byte
                                    tx_shift <= read_reg(reg_ptr);
                                    bit_cnt  <= 3'd7;
                                    state    <= ST_READ;
                                end else begin
                                    state <= ST_RECV_PTR;
                                    bit_cnt <= 3'd7;
                                    rx_shift<= 8'd0;
                                end
                            end else begin
                                state <= ST_IDLE; // ignore unknown address
                            end
                        end
                    end
                    ST_RECV_PTR: begin
                        if (scl_rise) begin
                            rx_shift[bit_cnt] <= filtered_sda;
                            if (bit_cnt == 0) begin
                                reg_ptr <= rx_shift; // store pointer
                                state   <= ST_ACK_PTR;
                            end else begin
                                bit_cnt <= bit_cnt - 3'd1;
                            end
                        end
                    end
                    ST_ACK_PTR: begin
                        if (scl_rise) begin
                            // after ACK, prepare for first data byte
                            state   <= ST_WRITE;
                            bit_cnt <= 3'd7;
                            rx_shift<= 8'd0;
                        end
                    end
                    ST_WRITE: begin
                        if (scl_rise) begin
                            rx_shift[bit_cnt] <= filtered_sda;
                            if (bit_cnt == 0) begin
                                // whole data byte received
                                // write to RW registers 0‑3 only
                                case (reg_ptr)
                                    8'd0: reg0_o <= rx_shift;
                                    8'd1: reg1_o <= rx_shift;
                                    8'd2: reg2_o <= rx_shift;
                                    8'd3: reg3_o <= rx_shift;
                                    default: ; // ignore writes to read‑only regs
                                endcase
                                // increment pointer
                                reg_ptr <= reg_ptr + 8'd1;
                                state   <= ST_ACK_WRITE;
                            end else begin
                                bit_cnt <= bit_cnt - 3'd1;
                            end
                        end
                    end
                    ST_ACK_WRITE: begin
                        if (scl_rise) begin
                            // after ACK, continue receiving next data byte
                            state   <= ST_WRITE;
                            bit_cnt <= 3'd7;
                            rx_shift<= 8'd0;
                        end
                    end
                    ST_READ: begin
                        // transmit bits; sda_o is driven low when TX bit = 0 (combinational)
                        if (scl_rise) begin
                            if (bit_cnt == 0) begin
                                state <= ST_WAIT_MASTER_ACK;
                            end else begin
                                bit_cnt <= bit_cnt - 3'd1;
                            end
                        end
                    end
                    ST_WAIT_MASTER_ACK: begin
                        if (scl_rise) begin
                            // Sample master's ACK bit (0 = ACK, 1 = NACK)
                            if (filtered_sda == 1'b0) begin
                                // master ACK – advance pointer, send next byte
                                reg_ptr <= reg_ptr + 8'd1;
                                tx_shift <= read_reg(reg_ptr + 8'd1); // next byte
                                bit_cnt  <= 3'd7;
                                state    <= ST_READ;
                            end else begin
                                // NACK – finish transfer
                                state <= ST_IDLE;
                            end
                        end
                    end
                    default: state <= ST_IDLE;
                endcase
            end
        end
    end

    // ------------------------------------------------------------
    //  Combinational drive of SDA (open‑drain)
    // ------------------------------------------------------------
    logic drive_low;

    always_comb begin
        drive_low = 1'b0;
        case (state)
            ST_ACK_ADDR:  if (addr_match)               drive_low = 1'b1;
            ST_ACK_PTR:                                 drive_low = 1'b1;
            ST_ACK_WRITE:                               drive_low = 1'b1;
            ST_READ: begin
                // drive only when SCL is low
                if (!filtered_scl) begin
                    drive_low = (tx_shift[bit_cnt] == 1'b0);
                end
            end
            default: drive_low = 1'b0;
        endcase
        sda_o = drive_low ? 1'b0 : 1'b1; // 0 = pull low, 1 = release
    end

endmodule
