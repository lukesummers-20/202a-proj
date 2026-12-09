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

    typedef enum logic [1:0] {S_IDLE, S_ADDR, S_WRITE, S_READ} state_t;

    state_t     state;
    logic       s1, s2;            // synchronizers
    logic       scl_f, sda_f;      // filtered inputs
    logic [2:0] fs, fd;            // filter counters
    logic       scl_prev, sda_prev;
    logic       scl_rise, scl_fall, sda_fall, sda_rise;
    logic       start_ev, stop_ev;
    logic [3:0] cnt;               // rising edges seen in current byte (0..9)
    logic [7:0] rx_sh;
    logic [7:0] tx_byte;
    logic [7:0] ptr;
    logic       first;             // next write byte is the pointer byte
    logic [7:0] rd_val;
    logic [7:0] r0, r1, r2, r3;

    // Read-data mux
    always_comb begin
        case (ptr)
            8'd0:    rd_val = r0;
            8'd1:    rd_val = r1;
            8'd2:    rd_val = r2;
            8'd3:    rd_val = r3;
            8'd4:    rd_val = reg4_i;
            8'd5:    rd_val = reg5_i;
            8'd6:    rd_val = reg6_i;
            8'd7:    rd_val = reg7_i;
            default: rd_val = 8'h00;
        endcase
    end

    // Edge / condition detection
    always_comb begin
        scl_rise  = scl_f & ~scl_prev;
        scl_fall  = ~scl_f & scl_prev;
        sda_fall  = ~sda_f & sda_prev;
        sda_rise  = sda_f & ~sda_prev;
        start_ev  = sda_fall & scl_f;
        stop_ev   = sda_rise & scl_f;
    end

    // Input synchronization and glitch filtering
    always_ff @(posedge clk) begin
        if (rst) begin
            s1        <= 1'b1;
            s2        <= 1'b1;
            scl_f     <= 1'b1;
            sda_f     <= 1'b1;
            fs        <= 3'd0;
            fd        <= 3'd0;
            scl_prev  <= 1'b1;
            sda_prev  <= 1'b1;
        end else begin
            s1       <= scl;
            s2       <= s1;
            scl_prev <= scl_f;
            sda_prev <= sda_f;
            if (s2 == scl_f) begin
                fs <= 3'd0;
            end else if (fs == 3'd4) begin
                scl_f <= s2;
                fs    <= 3'd0;
            end else begin
                fs <= fs + 3'd1;
            end
        end
    end

    // Separate filter for sda (kept in its own always_ff for clarity)
    logic sda_s1, sda_s2;
    always_ff @(posedge clk) begin
        if (rst) begin
            sda_s1 <= 1'b1;
            sda_s2 <= 1'b1;
            sda_f  <= 1'b1;
            fd     <= 3'd0;
        end else begin
            sda_s1 <= sda_i;
            sda_s2 <= sda_s1;
            if (sda_s2 == sda_f) begin
                fd <= 3'd0;
            end else if (fd == 3'd4) begin
                sda_f <= sda_s2;
                fd    <= 3'd0;
            end else begin
                fd <= fd + 3'd1;
            end
        end
    end

    // Protocol FSM and register file
    always_ff @(posedge clk) begin
        if (rst) begin
            state   <= S_IDLE;
            sda_o   <= 1'b1;
            cnt     <= 4'd0;
            ptr     <= 8'd0;
            first   <= 1'b0;
            rx_sh   <= 8'd0;
            tx_byte <= 8'd0;
            r0      <= 8'd0;
            r1      <= 8'd0;
            r2      <= 8'd0;
            r3      <= 8'd0;
        end else if (start_ev) begin
            state <= S_ADDR;
            cnt   <= 4'd0;
            sda_o <= 1'b1;
        end else if (stop_ev) begin
            state <= S_IDLE;
            cnt   <= 4'd0;
            sda_o <= 1'b1;
        end else begin
            case (state)
                S_IDLE: begin
                    // ignore the bus until next START
                end

                S_ADDR: begin
                    if (scl_rise && cnt < 4'd8) begin
                        rx_sh <= {rx_sh[6:0], sda_f};
                        cnt   <= cnt + 4'd1;
                    end else if (scl_fall) begin
                        if (cnt == 4'd8) begin
                            if (rx_sh[7:1] == 7'h3C) begin
                                sda_o <= 1'b0;   // acknowledge
                                cnt   <= 4'd9;
                            end else begin
                                sda_o <= 1'b1;   // not acknowledged
                                state <= S_IDLE;
                            end
                        end else if (cnt == 4'd9) begin
                            sda_o <= 1'b1;
                            cnt   <= 4'd0;
                            if (rx_sh[0]) begin
                                state   <= S_READ;
                                tx_byte <= rd_val;
                                ptr     <= ptr + 8'd1;
                                sda_o   <= rd_val[7];
                            end else begin
                                state <= S_WRITE;
                                first <= 1'b1;
                            end
                        end
                    end
                end

                S_WRITE: begin
                    if (scl_rise && cnt < 4'd8) begin
                        rx_sh <= {rx_sh[6:0], sda_f};
                        cnt   <= cnt + 4'd1;
                    end else if (scl_fall) begin
                        if (cnt == 4'd8) begin
                            sda_o <= 1'b0;   // acknowledge
                            cnt   <= 4'd9;
                        end else if (cnt == 4'd9) begin
                            sda_o <= 1'b1;   // release after ack
                            cnt   <= 4'd0;
                            if (first) begin
                                ptr   <= rx_sh;
                                first <= 1'b0;
                            end else begin
                                case (ptr)
                                    8'd0: r0 <= rx_sh;
                                    8'd1: r1 <= rx_sh;
                                    8'd2: r2 <= rx_sh;
                                    8'd3: r3 <= rx_sh;
                                    default: ;
                                endcase
                                ptr <= ptr + 8'd1;
                            end
                        end
                    end
                end

                S_READ: begin
                    if (scl_rise) begin
                        if (cnt < 4'd8) begin
                            cnt <= cnt + 4'd1;
                        end else if (cnt == 4'd8) begin
                            // master acknowledge sample
                            cnt <= 4'd9;
                            if (sda_f) state <= S_IDLE;   // NACK: stop sending
                        end
                    end else if (scl_fall) begin
                        if (cnt >= 4'd1 && cnt <= 4'd7) begin
                            sda_o <= tx_byte[3'd7 - cnt[2:0]];
                        end else if (cnt == 4'd8) begin
                            sda_o <= 1'b1;   // release for master's ack
                        end else if (cnt == 4'd9) begin
                            tx_byte <= rd_val;
                            ptr     <= ptr + 8'd1;
                            sda_o   <= rd_val[7];
                            cnt     <= 4'd0;
                        end
                    end
                end

                default: state <= S_IDLE;
            endcase
        end
    end

    assign reg0_o = r0;
    assign reg1_o = r1;
    assign reg2_o = r2;
    assign reg3_o = r3;

endmodule
