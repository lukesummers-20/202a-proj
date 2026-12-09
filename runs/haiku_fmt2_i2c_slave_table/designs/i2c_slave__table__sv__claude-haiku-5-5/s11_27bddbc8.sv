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

    typedef enum logic [1:0] {
        S_IDLE = 2'd0,
        S_ADDR = 2'd1,
        S_RX   = 2'd2,
        S_TX   = 2'd3
    } state_t;

    state_t state;

    // Synchronizers and glitch filters
    logic scl_ff1, scl_ff2, scl_s, scl_prev;
    logic sda_ff1, sda_ff2, sda_s, sda_prev;
    logic [2:0] scl_cnt, sda_cnt;

    // Events
    logic ev_start, ev_stop, ev_rise, ev_fall;

    // Protocol working registers
    logic [3:0] bc;          // bit counter 0..8 (8 = acknowledge pulse)
    logic [7:0] sh;          // shift register
    logic [7:0] ptr;         // register pointer
    logic [7:0] tx_byte;     // byte being transmitted
    logic       addr_ok;     // address matched
    logic       rw_r;        // direction bit of address
    logic       first;       // first write byte pending (sets pointer)

    logic [7:0] full;
    logic [7:0] rdval;
    logic [2:0] tidx;

    // ---------------- Glitch filters / synchronizers ----------------
    always_ff @(posedge clk) begin
        if (rst) begin
            scl_ff1 <= 1'b1;
            scl_ff2 <= 1'b1;
            scl_s   <= 1'b1;
            scl_cnt <= 3'd0;
            sda_ff1 <= 1'b1;
            sda_ff2 <= 1'b1;
            sda_s   <= 1'b1;
            sda_cnt <= 3'd0;
            scl_prev <= 1'b1;
            sda_prev <= 1'b1;
        end else begin
            scl_ff1 <= scl;
            scl_ff2 <= scl_ff1;
            if (scl_ff2 == scl_s) begin
                scl_cnt <= 3'd0;
            end else if (scl_cnt == 3'd4) begin
                scl_s   <= scl_ff2;
                scl_cnt <= 3'd0;
            end else begin
                scl_cnt <= scl_cnt + 3'd1;
            end

            sda_ff1 <= sda_i;
            sda_ff2 <= sda_ff1;
            if (sda_ff2 == sda_s) begin
                sda_cnt <= 3'd0;
            end else if (sda_cnt == 3'd4) begin
                sda_s   <= sda_ff2;
                sda_cnt <= 3'd0;
            end else begin
                sda_cnt <= sda_cnt + 3'd1;
            end

            scl_prev <= scl_s;
            sda_prev <= sda_s;
        end
    end

    // ---------------- Event detection ----------------
    always_comb begin
        ev_rise  = scl_s & ~scl_prev;
        ev_fall  = ~scl_s & scl_prev;
        ev_start = scl_s & sda_prev & ~sda_s;
        ev_stop  = scl_s & ~sda_prev & sda_s;
        full     = {sh[6:0], sda_s};
        tidx     = 3'd7 - bc[2:0];
    end

    // ---------------- Read value selected by pointer ----------------
    always_comb begin
        case (ptr)
            8'd0:    rdval = reg0_o;
            8'd1:    rdval = reg1_o;
            8'd2:    rdval = reg2_o;
            8'd3:    rdval = reg3_o;
            8'd4:    rdval = reg4_i;
            8'd5:    rdval = reg5_i;
            8'd6:    rdval = reg6_i;
            8'd7:    rdval = reg7_i;
            default: rdval = 8'h00;
        endcase
    end

    // ---------------- Protocol state machine ----------------
    always_ff @(posedge clk) begin
        if (rst) begin
            state    <= S_IDLE;
            sda_o    <= 1'b1;
            bc       <= 4'd0;
            sh       <= 8'd0;
            ptr      <= 8'd0;
            tx_byte  <= 8'd0;
            addr_ok  <= 1'b0;
            rw_r     <= 1'b0;
            first    <= 1'b0;
            reg0_o   <= 8'd0;
            reg1_o   <= 8'd0;
            reg2_o   <= 8'd0;
            reg3_o   <= 8'd0;
        end else if (ev_start) begin
            state <= S_ADDR;
            bc    <= 4'd0;
            sda_o <= 1'b1;
        end else if (ev_stop) begin
            state <= S_IDLE;
            sda_o <= 1'b1;
        end else if (ev_rise) begin
            case (state)
                S_ADDR: begin
                    if (bc < 4'd8) begin
                        sh <= full;
                        bc <= bc + 4'd1;
                        if (bc == 4'd7) begin
                            addr_ok <= (full[7:1] == 7'h3C);
                            rw_r    <= full[0];
                        end
                    end else begin
                        bc <= 4'd0;
                        if (!addr_ok) begin
                            state <= S_IDLE;
                        end else if (rw_r == 1'b0) begin
                            state <= S_RX;
                            first <= 1'b1;
                        end else begin
                            state   <= S_TX;
                            tx_byte <= rdval;
                            ptr     <= ptr + 8'd1;
                        end
                    end
                end

                S_RX: begin
                    if (bc < 4'd8) begin
                        sh <= full;
                        bc <= bc + 4'd1;
                        if (bc == 4'd7) begin
                            if (first) begin
                                ptr   <= full;
                                first <= 1'b0;
                            end else begin
                                case (ptr)
                                    8'd0: reg0_o <= full;
                                    8'd1: reg1_o <= full;
                                    8'd2: reg2_o <= full;
                                    8'd3: reg3_o <= full;
                                    default: ;
                                endcase
                                ptr <= ptr + 8'd1;
                            end
                        end
                    end else begin
                        bc <= 4'd0;
                    end
                end

                S_TX: begin
                    if (bc < 4'd8) begin
                        bc <= bc + 4'd1;
                    end else begin
                        bc <= 4'd0;
                        if (sda_s == 1'b0) begin
                            tx_byte <= rdval;
                            ptr     <= ptr + 8'd1;
                        end else begin
                            state <= S_IDLE;
                        end
                    end
                end

                default: ;
            endcase
        end else if (ev_fall) begin
            case (state)
                S_ADDR: begin
                    if (bc == 4'd8) begin
                        if (addr_ok) begin
                            sda_o <= 1'b0;
                        end else begin
                            sda_o <= 1'b1;
                        end
                    end else begin
                        sda_o <= 1'b1;
                    end
                end

                S_RX: begin
                    sda_o <= (bc == 4'd8) ? 1'b0 : 1'b1;
                end

                S_TX: begin
                    if (bc < 4'd8) begin
                        sda_o <= tx_byte[tidx];
                    end else begin
                        sda_o <= 1'b1;
                    end
                end

                default: sda_o <= 1'b1;
            endcase
        end
    end

endmodule
