module i2c_glitch_filter (
    input  logic clk,
    input  logic rst,
    input  logic d_in,
    output logic d_out
);
    logic       s1;
    logic       s2;
    logic [2:0] cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            s1    <= 1'b1;
            s2    <= 1'b1;
            d_out <= 1'b1;
            cnt   <= 3'd0;
        end else begin
            s1 <= d_in;
            s2 <= s1;
            if (s2 == d_out) begin
                cnt <= 3'd0;
            end else if (cnt == 3'd4) begin
                d_out <= s2;
                cnt   <= 3'd0;
            end else begin
                cnt <= cnt + 3'd1;
            end
        end
    end
endmodule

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
        S_ACK_RX_LO,
        S_ACK_RX_HI,
        S_TX,
        S_ACK_TX
    } state_t;

    state_t state;

    logic       scl_f;
    logic       sda_f;
    logic       scl_d;
    logic       sda_d;
    logic [7:0] sr;
    logic [3:0] bitcnt;
    logic       addr;
    logic       first;
    logic       to_tx;
    logic [7:0] ptr;
    logic [7:0] txsr;
    logic       m_ack;
    logic [7:0] rx_byte;
    logic [7:0] rd_byte;
    logic       start_ev;
    logic       stop_ev;
    logic       scl_rise;
    logic       scl_fall;

    i2c_glitch_filter u_flt_scl (
        .clk   (clk),
        .rst   (rst),
        .d_in  (scl),
        .d_out (scl_f)
    );

    i2c_glitch_filter u_flt_sda (
        .clk   (clk),
        .rst   (rst),
        .d_in  (sda_i),
        .d_out (sda_f)
    );

    always_comb begin
        rx_byte  = {sr[6:0], sda_f};
        scl_rise = scl_f & ~scl_d;
        scl_fall = ~scl_f & scl_d;
        start_ev = sda_d & ~sda_f & scl_f;
        stop_ev  = ~sda_d & sda_f & scl_f;
    end

    always_comb begin
        case (ptr)
            8'd0:    rd_byte = reg0_o;
            8'd1:    rd_byte = reg1_o;
            8'd2:    rd_byte = reg2_o;
            8'd3:    rd_byte = reg3_o;
            8'd4:    rd_byte = reg4_i;
            8'd5:    rd_byte = reg5_i;
            8'd6:    rd_byte = reg6_i;
            8'd7:    rd_byte = reg7_i;
            default: rd_byte = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state  <= S_IDLE;
            scl_d  <= 1'b1;
            sda_d  <= 1'b1;
            sda_o  <= 1'b1;
            sr     <= 8'h00;
            bitcnt <= 4'd0;
            addr   <= 1'b0;
            first  <= 1'b0;
            to_tx  <= 1'b0;
            ptr    <= 8'h00;
            txsr   <= 8'h00;
            m_ack  <= 1'b0;
            reg0_o <= 8'h00;
            reg1_o <= 8'h00;
            reg2_o <= 8'h00;
            reg3_o <= 8'h00;
        end else begin
            scl_d <= scl_f;
            sda_d <= sda_f;

            if (start_ev) begin
                state  <= S_RX;
                bitcnt <= 4'd0;
                addr   <= 1'b1;
                to_tx  <= 1'b0;
                sda_o  <= 1'b1;
            end else if (stop_ev) begin
                state  <= S_IDLE;
                sda_o  <= 1'b1;
                to_tx  <= 1'b0;
            end else begin
                case (state)
                    S_IDLE: begin
                        // ignore everything until the next START
                    end

                    S_RX: begin
                        if (scl_rise) begin
                            sr     <= rx_byte;
                            bitcnt <= bitcnt + 4'd1;
                            if (bitcnt == 4'd7) begin
                                if (addr) begin
                                    if (rx_byte[7:1] == 7'h3C) begin
                                        addr  <= 1'b0;
                                        first <= ~rx_byte[0];
                                        to_tx <= rx_byte[0];
                                        state <= S_ACK_RX_LO;
                                    end else begin
                                        state <= S_IDLE;
                                    end
                                end else begin
                                    state <= S_ACK_RX_LO;
                                    if (first) begin
                                        ptr   <= rx_byte;
                                        first <= 1'b0;
                                    end else begin
                                        ptr <= ptr + 8'd1;
                                        case (ptr)
                                            8'd0: reg0_o <= rx_byte;
                                            8'd1: reg1_o <= rx_byte;
                                            8'd2: reg2_o <= rx_byte;
                                            8'd3: reg3_o <= rx_byte;
                                            default: ;
                                        endcase
                                    end
                                end
                            end
                        end
                    end

                    S_ACK_RX_LO: begin
                        if (scl_fall) begin
                            sda_o <= 1'b0;
                            state <= S_ACK_RX_HI;
                        end
                    end

                    S_ACK_RX_HI: begin
                        if (scl_fall) begin
                            if (to_tx) begin
                                sda_o <= rd_byte[7];
                                txsr  <= {rd_byte[6:0], 1'b0};
                                bitcnt <= 4'd1;
                                to_tx <= 1'b0;
                                state <= S_TX;
                            end else begin
                                sda_o  <= 1'b1;
                                bitcnt <= 4'd0;
                                state  <= S_RX;
                            end
                        end
                    end

                    S_TX: begin
                        if (scl_fall) begin
                            if (bitcnt == 4'd8) begin
                                sda_o <= 1'b1;
                                ptr   <= ptr + 8'd1;
                                state <= S_ACK_TX;
                            end else begin
                                sda_o  <= txsr[7];
                                txsr   <= {txsr[6:0], 1'b0};
                                bitcnt <= bitcnt + 4'd1;
                            end
                        end
                    end

                    S_ACK_TX: begin
                        if (scl_rise) begin
                            m_ack <= ~sda_f;
                        end else if (scl_fall) begin
                            if (m_ack) begin
                                sda_o  <= rd_byte[7];
                                txsr   <= {rd_byte[6:0], 1'b0};
                                bitcnt <= 4'd1;
                                state  <= S_TX;
                            end else begin
                                sda_o <= 1'b1;
                                state <= S_IDLE;
                            end
                        end
                    end

                    default: state <= S_IDLE;
                endcase
            end
        end
    end

endmodule
