module i2c_glitch_filter (
    input  logic clk,
    input  logic rst,
    input  logic din,
    output logic q
);
    logic s1, s2;
    logic [2:0] cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            s1  <= 1'b1;
            s2  <= 1'b1;
            q   <= 1'b1;
            cnt <= 3'd0;
        end else begin
            s1 <= din;
            s2 <= s1;
            if (s2 == q) begin
                cnt <= 3'd0;
            end else if (cnt == 3'd4) begin
                q   <= s2;
                cnt <= 3'd0;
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
        S_IDLE, S_RX, S_ACK_PRE, S_ACK, S_TX, S_ACKRX_RISE, S_ACKRX_FALL
    } state_t;
    typedef enum logic [1:0] {K_ADDR, K_PTR, K_DATA} kind_t;

    state_t state;
    kind_t  kind;

    logic scl_f, sda_f, scl_p, sda_p;
    logic scl_rise, scl_fall, start_c, stop_c;

    logic [7:0] ptr;
    logic [7:0] sh;
    logic [7:0] tx_sh;
    logic [2:0] bitcnt;
    logic       is_read;

    logic [7:0] rcv_byte;
    logic [7:0] rdata;

    i2c_glitch_filter u_fscl (.clk(clk), .rst(rst), .din(scl),   .q(scl_f));
    i2c_glitch_filter u_fsda (.clk(clk), .rst(rst), .din(sda_i), .q(sda_f));

    assign scl_rise = scl_f & ~scl_p;
    assign scl_fall = ~scl_f & scl_p;
    assign start_c  = scl_f & sda_p & ~sda_f;
    assign stop_c   = scl_f & ~sda_p & sda_f;

    assign rcv_byte = {sh[6:0], sda_f};

    always_comb begin
        case (ptr)
            8'd0:    rdata = reg0_o;
            8'd1:    rdata = reg1_o;
            8'd2:    rdata = reg2_o;
            8'd3:    rdata = reg3_o;
            8'd4:    rdata = reg4_i;
            8'd5:    rdata = reg5_i;
            8'd6:    rdata = reg6_i;
            8'd7:    rdata = reg7_i;
            default: rdata = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_p   <= 1'b1;
            sda_p   <= 1'b1;
            state   <= S_IDLE;
            kind    <= K_ADDR;
            sda_o   <= 1'b1;
            ptr     <= 8'd0;
            sh      <= 8'd0;
            tx_sh   <= 8'd0;
            bitcnt  <= 3'd0;
            is_read <= 1'b0;
            reg0_o  <= 8'd0;
            reg1_o  <= 8'd0;
            reg2_o  <= 8'd0;
            reg3_o  <= 8'd0;
        end else begin
            scl_p <= scl_f;
            sda_p <= sda_f;
            if (start_c) begin
                state  <= S_RX;
                kind   <= K_ADDR;
                bitcnt <= 3'd0;
                sda_o  <= 1'b1;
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
                            sh <= rcv_byte;
                            if (bitcnt == 3'd7) begin
                                bitcnt <= 3'd0;
                                case (kind)
                                    K_ADDR: begin
                                        if (rcv_byte[7:1] == 7'h3C) begin
                                            is_read <= rcv_byte[0];
                                            kind    <= K_PTR;
                                            state   <= S_ACK_PRE;
                                        end else begin
                                            state <= S_IDLE;
                                        end
                                    end
                                    K_PTR: begin
                                        ptr   <= rcv_byte;
                                        kind  <= K_DATA;
                                        state <= S_ACK_PRE;
                                    end
                                    default: begin
                                        case (ptr)
                                            8'd0: reg0_o <= rcv_byte;
                                            8'd1: reg1_o <= rcv_byte;
                                            8'd2: reg2_o <= rcv_byte;
                                            8'd3: reg3_o <= rcv_byte;
                                            default: ;
                                        endcase
                                        ptr   <= ptr + 8'd1;
                                        state <= S_ACK_PRE;
                                    end
                                endcase
                            end else begin
                                bitcnt <= bitcnt + 3'd1;
                            end
                        end
                    end
                    S_ACK_PRE: begin
                        if (scl_fall) begin
                            sda_o <= 1'b0;
                            state <= S_ACK;
                        end
                    end
                    S_ACK: begin
                        if (scl_fall) begin
                            bitcnt <= 3'd0;
                            if (is_read) begin
                                sda_o <= rdata[7];
                                tx_sh <= rdata;
                                state <= S_TX;
                            end else begin
                                sda_o <= 1'b1;
                                state <= S_RX;
                            end
                        end
                    end
                    S_TX: begin
                        if (scl_rise && bitcnt == 3'd7) begin
                            ptr <= ptr + 8'd1;
                        end
                        if (scl_fall) begin
                            if (bitcnt == 3'd7) begin
                                sda_o  <= 1'b1;
                                bitcnt <= 3'd0;
                                state  <= S_ACKRX_RISE;
                            end else begin
                                bitcnt <= bitcnt + 3'd1;
                                sda_o  <= tx_sh[6];
                                tx_sh  <= {tx_sh[6:0], 1'b0};
                            end
                        end
                    end
                    S_ACKRX_RISE: begin
                        if (scl_rise) begin
                            if (sda_f) state <= S_IDLE;
                            else       state <= S_ACKRX_FALL;
                        end
                    end
                    S_ACKRX_FALL: begin
                        if (scl_fall) begin
                            bitcnt <= 3'd0;
                            sda_o  <= rdata[7];
                            tx_sh  <= rdata;
                            state  <= S_TX;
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
