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
        S_WR   = 2'd2,
        S_RD   = 2'd3
    } state_t;

    state_t state;

    // Synchronizers and glitch filters
    logic scl_m, scl_s, sda_m, sda_s;
    logic scl_f, sda_f;
    logic scl_prev, sda_prev;
    logic [2:0] scl_dcnt, sda_dcnt;

    // Edge events (single clk pulses)
    logic scl_rise, scl_fall, sda_fall, sda_rise, start_ev, stop_ev;

    // Byte engine
    logic [3:0] cnt;        // number of scl rises seen in current byte (0..9)
    logic [7:0] rx_shift;
    logic [7:0] tx_shift;
    logic [7:0] ptr;
    logic       first;
    logic       ack_seen;
    logic [7:0] rdval;

    function automatic logic [7:0] readval(input logic [7:0] p);
        case (p)
            8'd0:    readval = reg0_o;
            8'd1:    readval = reg1_o;
            8'd2:    readval = reg2_o;
            8'd3:    readval = reg3_o;
            8'd4:    readval = reg4_i;
            8'd5:    readval = reg5_i;
            8'd6:    readval = reg6_i;
            8'd7:    readval = reg7_i;
            default: readval = 8'h00;
        endcase
    endfunction

    always_comb begin
        rdval    = readval(ptr);
        scl_rise = scl_f & ~scl_prev;
        scl_fall = ~scl_f & scl_prev;
        sda_fall = sda_prev & ~sda_f;
        sda_rise = ~sda_prev & sda_f;
        start_ev = sda_fall & scl_f;
        stop_ev  = sda_rise & scl_f;
    end

    // Input synchronization and glitch filtering (change only after 5 consecutive differing samples)
    always_ff @(posedge clk) begin
        if (rst) begin
            scl_m     <= 1'b1;
            scl_s     <= 1'b1;
            sda_m     <= 1'b1;
            sda_s     <= 1'b1;
            scl_f     <= 1'b1;
            sda_f     <= 1'b1;
            scl_prev  <= 1'b1;
            sda_prev  <= 1'b1;
            scl_dcnt  <= 3'd0;
            sda_dcnt  <= 3'd0;
        end else begin
            scl_m    <= scl;
            scl_s    <= scl_m;
            sda_m    <= sda_i;
            sda_s    <= sda_m;
            scl_prev <= scl_f;
            sda_prev <= sda_f;

            if (scl_s != scl_f) begin
                if (scl_dcnt == 3'd4) begin
                    scl_f    <= scl_s;
                    scl_dcnt <= 3'd0;
                end else begin
                    scl_dcnt <= scl_dcnt + 3'd1;
                end
            end else begin
                scl_dcnt <= 3'd0;
            end

            if (sda_s != sda_f) begin
                if (sda_dcnt == 3'd4) begin
                    sda_f    <= sda_s;
                    sda_dcnt <= 3'd0;
                end else begin
                    sda_dcnt <= sda_dcnt + 3'd1;
                end
            end else begin
                sda_dcnt <= 3'd0;
            end
        end
    end

    // Protocol state machine
    always_ff @(posedge clk) begin
        if (rst) begin
            state    <= S_IDLE;
            sda_o    <= 1'b1;
            cnt      <= 4'd0;
            ptr      <= 8'd0;
            first    <= 1'b0;
            ack_seen <= 1'b0;
            rx_shift <= 8'd0;
            tx_shift <= 8'd0;
            reg0_o   <= 8'd0;
            reg1_o   <= 8'd0;
            reg2_o   <= 8'd0;
            reg3_o   <= 8'd0;
        end else if (start_ev) begin
            state <= S_ADDR;
            cnt   <= 4'd0;
            sda_o <= 1'b1;
        end else if (stop_ev) begin
            state <= S_IDLE;
            sda_o <= 1'b1;
        end else begin
            case (state)
                S_IDLE: begin
                    sda_o <= 1'b1;
                end

                S_ADDR: begin
                    if (scl_rise) begin
                        if (cnt < 4'd8) rx_shift <= {rx_shift[6:0], sda_f};
                        cnt <= cnt + 4'd1;
                    end else if (scl_fall) begin
                        if (cnt == 4'd8) begin
                            if (rx_shift[7:1] == 7'h3C) begin
                                sda_o <= 1'b0;          // acknowledge
                            end else begin
                                sda_o <= 1'b1;          // not ours: ignore until next START
                                state <= S_IDLE;
                            end
                        end else if (cnt == 4'd9) begin
                            cnt <= 4'd0;
                            if (rx_shift[0]) begin
                                state  <= S_RD;
                                sda_o  <= rdval[7];
                                tx_shift <= {rdval[6:0], 1'b0};
                            end else begin
                                state <= S_WR;
                                first <= 1'b1;
                                sda_o <= 1'b1;
                            end
                        end
                    end
                end

                S_WR: begin
                    if (scl_rise) begin
                        if (cnt < 4'd8) rx_shift <= {rx_shift[6:0], sda_f};
                        cnt <= cnt + 4'd1;
                    end else if (scl_fall) begin
                        if (cnt == 4'd8) begin
                            sda_o <= 1'b0;              // acknowledge
                        end else if (cnt == 4'd9) begin
                            sda_o <= 1'b1;
                            cnt   <= 4'd0;
                            if (first) begin
                                ptr   <= rx_shift;
                                first <= 1'b0;
                            end else begin
                                case (ptr)
                                    8'd0: reg0_o <= rx_shift;
                                    8'd1: reg1_o <= rx_shift;
                                    8'd2: reg2_o <= rx_shift;
                                    8'd3: reg3_o <= rx_shift;
                                    default: ;
                                endcase
                                ptr <= ptr + 8'd1;
                            end
                        end
                    end
                end

                S_RD: begin
                    if (scl_rise) begin
                        if (cnt == 4'd8) ack_seen <= ~sda_f;
                        cnt <= cnt + 4'd1;
                    end else if (scl_fall) begin
                        if (cnt < 4'd8) begin
                            sda_o    <= tx_shift[7];
                            tx_shift <= {tx_shift[6:0], 1'b0};
                        end else if (cnt == 4'd8) begin
                            sda_o <= 1'b1;              // release for master's ACK/NACK
                            ptr   <= ptr + 8'd1;
                        end else begin                  // cnt == 9
                            if (ack_seen) begin
                                sda_o    <= rdval[7];
                                tx_shift <= {rdval[6:0], 1'b0};
                                cnt      <= 4'd0;
                            end else begin
                                sda_o <= 1'b1;
                                state <= S_IDLE;
                            end
                        end
                    end
                end

                default: begin
                    state <= S_IDLE;
                    sda_o <= 1'b1;
                end
            endcase
        end
    end

endmodule
