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

    typedef enum logic [3:0] {
        S_IDLE,
        S_ARX,
        S_AACK,
        S_AWAIT,
        S_DRX,
        S_DACK,
        S_DWAIT,
        S_TX,
        S_TXACK,
        S_TXNEXT
    } state_t;

    state_t state;

    // ------------------------------------------------------------------
    // Input synchronisation and glitch filter (pulses of <=4 clk ignored)
    // ------------------------------------------------------------------
    logic scl_s1, scl_s2, sda_s1, sda_s2;
    logic scl_f, sda_f;
    logic [2:0] scl_cnt, sda_cnt;
    logic scl_prev, sda_prev;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s1  <= 1'b1;
            scl_s2  <= 1'b1;
            sda_s1  <= 1'b1;
            sda_s2  <= 1'b1;
        end else begin
            scl_s1  <= scl;
            scl_s2  <= scl_s1;
            sda_s1  <= sda_i;
            sda_s2  <= sda_s1;
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_f   <= 1'b1;
            sda_f   <= 1'b1;
            scl_cnt <= '0;
            sda_cnt <= '0;
        end else begin
            if (scl_s2 == scl_f) begin
                scl_cnt <= '0;
            end else if (scl_cnt == 3'd4) begin
                scl_f   <= scl_s2;
                scl_cnt <= '0;
            end else begin
                scl_cnt <= scl_cnt + 3'd1;
            end

            if (sda_s2 == sda_f) begin
                sda_cnt <= '0;
            end else if (sda_cnt == 3'd4) begin
                sda_f   <= sda_s2;
                sda_cnt <= '0;
            end else begin
                sda_cnt <= sda_cnt + 3'd1;
            end
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_prev <= 1'b1;
            sda_prev <= 1'b1;
        end else begin
            scl_prev <= scl_f;
            sda_prev <= sda_f;
        end
    end

    logic scl_rise, scl_fall, start_ev, stop_ev;
    always_comb begin
        scl_rise = scl_f & ~scl_prev;
        scl_fall = ~scl_f & scl_prev;
        start_ev = ~sda_f & sda_prev & scl_f;
        stop_ev  = sda_f & ~sda_prev & scl_f;
    end

    // ------------------------------------------------------------------
    // Protocol state machine
    // ------------------------------------------------------------------
    logic [3:0] cnt;
    logic [7:0] sh;       // receive shift register
    logic [7:0] tx_sh;    // transmit shift register
    logic [7:0] ptr;      // register pointer
    logic       rw_read;  // direction of current transfer (1 = read)
    logic       first;    // next received data byte is the pointer byte

    logic [7:0] rv;       // value of register selected by pointer
    always_comb begin
        case (ptr)
            8'd0:    rv = reg0_o;
            8'd1:    rv = reg1_o;
            8'd2:    rv = reg2_o;
            8'd3:    rv = reg3_o;
            8'd4:    rv = reg4_i;
            8'd5:    rv = reg5_i;
            8'd6:    rv = reg6_i;
            8'd7:    rv = reg7_i;
            default: rv = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state   <= S_IDLE;
            sda_o   <= 1'b1;
            cnt     <= '0;
            sh      <= '0;
            tx_sh   <= '0;
            ptr     <= '0;
            first   <= 1'b0;
            rw_read <= 1'b0;
            reg0_o  <= '0;
            reg1_o  <= '0;
            reg2_o  <= '0;
            reg3_o  <= '0;
        end else if (start_ev) begin
            state <= S_ARX;
            cnt   <= '0;
            sda_o <= 1'b1;
        end else if (stop_ev) begin
            state <= S_IDLE;
            sda_o <= 1'b1;
        end else begin
            case (state)
                S_IDLE: begin
                    // ignore the bus until the next START
                end

                S_ARX: begin
                    if (scl_rise) begin
                        sh <= {sh[6:0], sda_f};
                        if (cnt == 4'd7) begin
                            state <= S_AACK;
                            cnt   <= '0;
                        end else begin
                            cnt <= cnt + 4'd1;
                        end
                    end
                end

                S_AACK: begin
                    if (scl_fall) begin
                        if (sh[7:1] == 7'h3C) begin
                            sda_o   <= 1'b0;
                            rw_read <= sh[0];
                            first   <= ~sh[0];
                            state   <= S_AWAIT;
                        end else begin
                            sda_o <= 1'b1;
                            state <= S_IDLE;
                        end
                    end
                end

                S_AWAIT: begin
                    if (scl_fall) begin
                        cnt <= '0;
                        if (rw_read) begin
                            sda_o <= rv[7];
                            tx_sh <= {rv[6:0], 1'b0};
                            ptr   <= ptr + 8'd1;
                            state <= S_TX;
                        end else begin
                            sda_o <= 1'b1;
                            state <= S_DRX;
                        end
                    end
                end

                S_DRX: begin
                    if (scl_rise) begin
                        sh <= {sh[6:0], sda_f};
                        if (cnt == 4'd7) begin
                            state <= S_DACK;
                            cnt   <= '0;
                        end else begin
                            cnt <= cnt + 4'd1;
                        end
                    end
                end

                S_DACK: begin
                    if (scl_fall) begin
                        sda_o <= 1'b0;
                        if (first) begin
                            ptr   <= sh;
                            first <= 1'b0;
                        end else begin
                            if (ptr[7:2] == 6'd0) begin
                                case (ptr[1:0])
                                    2'd0: reg0_o <= sh;
                                    2'd1: reg1_o <= sh;
                                    2'd2: reg2_o <= sh;
                                    default: reg3_o <= sh;
                                endcase
                            end
                            ptr <= ptr + 8'd1;
                        end
                        state <= S_DWAIT;
                    end
                end

                S_DWAIT: begin
                    if (scl_fall) begin
                        sda_o <= 1'b1;
                        cnt   <= '0;
                        state <= S_DRX;
                    end
                end

                S_TX: begin
                    if (scl_rise) begin
                        cnt <= cnt + 4'd1;
                    end else if (scl_fall) begin
                        if (cnt == 4'd8) begin
                            sda_o <= 1'b1;
                            state <= S_TXACK;
                        end else begin
                            sda_o <= tx_sh[7];
                            tx_sh <= {tx_sh[6:0], 1'b0};
                        end
                    end
                end

                S_TXACK: begin
                    if (scl_rise) begin
                        if (sda_f) begin
                            state <= S_IDLE;   // master NACK
                        end else begin
                            state <= S_TXNEXT; // master ACK
                        end
                    end
                end

                S_TXNEXT: begin
                    if (scl_fall) begin
                        sda_o <= rv[7];
                        tx_sh <= {rv[6:0], 1'b0};
                        ptr   <= ptr + 8'd1;
                        cnt   <= '0;
                        state <= S_TX;
                    end
                end

                default: state <= S_IDLE;
            endcase
        end
    end

endmodule
