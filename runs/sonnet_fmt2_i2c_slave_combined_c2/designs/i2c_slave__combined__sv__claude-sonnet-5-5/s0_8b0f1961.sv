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
        S_RX_ADDR,
        S_RX_PTR,
        S_RX_DATA,
        S_ACK_RX,
        S_TX,
        S_TX_ACK
    } state_t;

    state_t state, next_st;

    // synchronizers and glitch filters
    logic scl_s1, scl_s2, sda_s1, sda_s2;
    logic scl_f, sda_f, scl_p, sda_p;
    logic [2:0] scl_cnt, sda_cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s1 <= 1'b1; scl_s2 <= 1'b1;
            sda_s1 <= 1'b1; sda_s2 <= 1'b1;
            scl_f  <= 1'b1; sda_f  <= 1'b1;
            scl_p  <= 1'b1; sda_p  <= 1'b1;
            scl_cnt <= 3'd0; sda_cnt <= 3'd0;
        end else begin
            scl_s1 <= scl;  scl_s2 <= scl_s1;
            sda_s1 <= sda_i; sda_s2 <= sda_s1;
            scl_p <= scl_f;
            sda_p <= sda_f;
            if (scl_s2 == scl_f) begin
                scl_cnt <= 3'd0;
            end else if (scl_cnt == 3'd4) begin
                scl_cnt <= 3'd0;
                scl_f <= scl_s2;
            end else begin
                scl_cnt <= scl_cnt + 3'd1;
            end
            if (sda_s2 == sda_f) begin
                sda_cnt <= 3'd0;
            end else if (sda_cnt == 3'd4) begin
                sda_cnt <= 3'd0;
                sda_f <= sda_s2;
            end else begin
                sda_cnt <= sda_cnt + 3'd1;
            end
        end
    end

    logic scl_rise, scl_fall, start_c, stop_c;
    always_comb begin
        scl_rise = scl_f & ~scl_p;
        scl_fall = ~scl_f & scl_p;
        start_c  = ~sda_f & sda_p & scl_f;
        stop_c   = sda_f & ~sda_p & scl_f;
    end

    logic [7:0] ptr;
    logic [7:0] sh;
    logic [7:0] txsh;
    logic [3:0] bitcnt;
    logic       mack_n;
    logic       rw;

    logic [7:0] rd_val;
    always_comb begin
        case (ptr)
            8'd0: rd_val = reg0_o;
            8'd1: rd_val = reg1_o;
            8'd2: rd_val = reg2_o;
            8'd3: rd_val = reg3_o;
            8'd4: rd_val = reg4_i;
            8'd5: rd_val = reg5_i;
            8'd6: rd_val = reg6_i;
            8'd7: rd_val = reg7_i;
            default: rd_val = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state  <= S_IDLE;
            next_st <= S_IDLE;
            sda_o  <= 1'b1;
            bitcnt <= 4'd0;
            mack_n <= 1'b1;
            rw     <= 1'b0;
        end else begin
            if (start_c) begin
                state  <= S_RX_ADDR;
                sda_o  <= 1'b1;
                bitcnt <= 4'd0;
            end else if (stop_c) begin
                state  <= S_IDLE;
                sda_o  <= 1'b1;
                bitcnt <= 4'd0;
            end else begin
                case (state)
                    S_IDLE: begin
                        sda_o <= 1'b1;
                    end
                    S_RX_ADDR, S_RX_PTR, S_RX_DATA: begin
                        if (scl_rise) begin
                            if (bitcnt < 4'd8) begin
                                sh <= {sh[6:0], sda_f};
                                bitcnt <= bitcnt + 4'd1;
                            end
                        end else if (scl_fall && bitcnt == 4'd8) begin
                            bitcnt <= 4'd0;
                            if (state == S_RX_ADDR) begin
                                if (sh[7:1] == 7'h3C) begin
                                    sda_o <= 1'b0;
                                    state <= S_ACK_RX;
                                    rw <= sh[0];
                                    next_st <= sh[0] ? S_TX : S_RX_PTR;
                                end else begin
                                    state <= S_IDLE;
                                    sda_o <= 1'b1;
                                end
                            end else if (state == S_RX_PTR) begin
                                ptr <= sh;
                                sda_o <= 1'b0;
                                state <= S_ACK_RX;
                                next_st <= S_RX_DATA;
                            end else begin
                                case (ptr)
                                    8'd0: reg0_o <= sh;
                                    8'd1: reg1_o <= sh;
                                    8'd2: reg2_o <= sh;
                                    8'd3: reg3_o <= sh;
                                    default: ;
                                endcase
                                ptr <= ptr + 8'd1;
                                sda_o <= 1'b0;
                                state <= S_ACK_RX;
                                next_st <= S_RX_DATA;
                            end
                        end
                    end
                    S_ACK_RX: begin
                        if (scl_fall) begin
                            bitcnt <= 4'd0;
                            state <= next_st;
                            if (next_st == S_TX) begin
                                txsh <= rd_val;
                                sda_o <= rd_val[7];
                                ptr <= ptr + 8'd1;
                                bitcnt <= 4'd1;
                            end else begin
                                sda_o <= 1'b1;
                            end
                        end
                    end
                    S_TX: begin
                        if (scl_fall) begin
                            if (bitcnt < 4'd8) begin
                                sda_o <= txsh[3'd7 - bitcnt[2:0]];
                                bitcnt <= bitcnt + 4'd1;
                            end else begin
                                sda_o <= 1'b1;
                                bitcnt <= 4'd0;
                                state <= S_TX_ACK;
                            end
                        end
                    end
                    S_TX_ACK: begin
                        if (scl_rise) begin
                            mack_n <= sda_f;
                        end else if (scl_fall) begin
                            if (!mack_n) begin
                                txsh <= rd_val;
                                sda_o <= rd_val[7];
                                ptr <= ptr + 8'd1;
                                bitcnt <= 4'd1;
                                state <= S_TX;
                            end else begin
                                sda_o <= 1'b1;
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
