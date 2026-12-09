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

    typedef enum logic [2:0] {
        S_IDLE,
        S_RX,
        S_ACKWAIT,
        S_ACK,
        S_TX,
        S_TXACK
    } state_t;

    state_t state;

    // ---------------- input synchronisation and glitch filter ----------------
    logic scl_s1, scl_s2, sda_s1, sda_s2;
    logic scl_f, sda_f, scl_q, sda_q;
    logic [2:0] scl_cnt, sda_cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s1 <= 1'b1; scl_s2 <= 1'b1;
            sda_s1 <= 1'b1; sda_s2 <= 1'b1;
            scl_f  <= 1'b1; sda_f  <= 1'b1;
            scl_q  <= 1'b1; sda_q  <= 1'b1;
            scl_cnt <= 3'd0; sda_cnt <= 3'd0;
        end else begin
            scl_s1 <= scl;  scl_s2 <= scl_s1;
            sda_s1 <= sda_i; sda_s2 <= sda_s1;
            scl_q <= scl_f;
            sda_q <= sda_f;
            if (scl_s2 != scl_f) begin
                if (scl_cnt == 3'd4) begin
                    scl_f   <= scl_s2;
                    scl_cnt <= 3'd0;
                end else begin
                    scl_cnt <= scl_cnt + 3'd1;
                end
            end else begin
                scl_cnt <= 3'd0;
            end
            if (sda_s2 != sda_f) begin
                if (sda_cnt == 3'd4) begin
                    sda_f   <= sda_s2;
                    sda_cnt <= 3'd0;
                end else begin
                    sda_cnt <= sda_cnt + 3'd1;
                end
            end else begin
                sda_cnt <= 3'd0;
            end
        end
    end

    logic scl_rise, scl_fall, start_c, stop_c;
    always_comb begin
        scl_rise = scl_f & ~scl_q;
        scl_fall = ~scl_f & scl_q;
        start_c  = ~sda_f & sda_q & scl_f;
        stop_c   = sda_f & ~sda_q & scl_f;
    end

    // ---------------- registers and protocol ----------------
    logic [7:0] rg0, rg1, rg2, rg3;
    logic [7:0] ptr;
    logic [7:0] sh;
    logic [7:0] tx_sh;
    logic [3:0] cnt;
    logic       is_addr;
    logic       first;
    logic       rw;       // 1 = read
    logic       m_ack;

    assign reg0_o = rg0;
    assign reg1_o = rg1;
    assign reg2_o = rg2;
    assign reg3_o = rg3;

    logic [7:0] rd_val;
    always_comb begin
        case (ptr)
            8'd0:    rd_val = rg0;
            8'd1:    rd_val = rg1;
            8'd2:    rd_val = rg2;
            8'd3:    rd_val = rg3;
            8'd4:    rd_val = reg4_i;
            8'd5:    rd_val = reg5_i;
            8'd6:    rd_val = reg6_i;
            8'd7:    rd_val = reg7_i;
            default: rd_val = 8'h00;
        endcase
    end

    logic [7:0] rx_byte;
    always_comb rx_byte = {sh[6:0], sda_f};

    always_ff @(posedge clk) begin
        if (rst) begin
            state   <= S_IDLE;
            sda_o   <= 1'b1;
            rg0     <= 8'h00;
            rg1     <= 8'h00;
            rg2     <= 8'h00;
            rg3     <= 8'h00;
            ptr     <= 8'h00;
            sh      <= 8'h00;
            tx_sh   <= 8'h00;
            cnt     <= 4'd0;
            is_addr <= 1'b1;
            first   <= 1'b0;
            rw      <= 1'b0;
            m_ack   <= 1'b0;
        end else begin
            if (start_c) begin
                state   <= S_RX;
                sda_o   <= 1'b1;
                cnt     <= 4'd0;
                is_addr <= 1'b1;
            end else if (stop_c) begin
                state <= S_IDLE;
                sda_o <= 1'b1;
            end else begin
                case (state)
                    S_IDLE: begin
                        sda_o <= 1'b1;
                    end

                    S_RX: begin
                        if (scl_rise) begin
                            sh <= rx_byte;
                            if (cnt == 4'd7) begin
                                cnt   <= 4'd0;
                                state <= S_ACKWAIT;
                                if (is_addr) begin
                                    if (rx_byte[7:1] == 7'h3C) begin
                                        rw <= rx_byte[0];
                                        first <= ~rx_byte[0];
                                    end else begin
                                        // not our address: flagged by rw/first not used
                                        state <= S_IDLE;
                                    end
                                end else begin
                                    if (first) begin
                                        ptr   <= rx_byte;
                                        first <= 1'b0;
                                    end else begin
                                        case (ptr)
                                            8'd0: rg0 <= rx_byte;
                                            8'd1: rg1 <= rx_byte;
                                            8'd2: rg2 <= rx_byte;
                                            8'd3: rg3 <= rx_byte;
                                            default: ;
                                        endcase
                                        ptr <= ptr + 8'd1;
                                    end
                                end
                            end else begin
                                cnt <= cnt + 4'd1;
                            end
                        end
                    end

                    S_ACKWAIT: begin
                        if (scl_fall) begin
                            sda_o <= 1'b0;
                            state <= S_ACK;
                        end
                    end

                    S_ACK: begin
                        if (scl_fall) begin
                            if (rw && is_addr) begin
                                tx_sh <= rd_val;
                                sda_o <= rd_val[7];
                                cnt   <= 4'd0;
                                ptr   <= ptr + 8'd1;
                                state <= S_TX;
                            end else begin
                                sda_o   <= 1'b1;
                                cnt     <= 4'd0;
                                is_addr <= 1'b0;
                                state   <= S_RX;
                            end
                        end
                    end

                    S_TX: begin
                        if (scl_fall) begin
                            if (cnt == 4'd7) begin
                                sda_o <= 1'b1;
                                cnt   <= 4'd0;
                                state <= S_TXACK;
                            end else begin
                                sda_o <= tx_sh[6];
                                tx_sh <= {tx_sh[6:0], 1'b0};
                                cnt   <= cnt + 4'd1;
                            end
                        end
                    end

                    S_TXACK: begin
                        sda_o <= 1'b1;
                        if (scl_rise) begin
                            m_ack <= ~sda_f;
                        end
                        if (scl_fall) begin
                            if (m_ack) begin
                                tx_sh <= rd_val;
                                sda_o <= rd_val[7];
                                cnt   <= 4'd0;
                                ptr   <= ptr + 8'd1;
                                state <= S_TX;
                            end else begin
                                state <= S_IDLE;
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
    end

endmodule
