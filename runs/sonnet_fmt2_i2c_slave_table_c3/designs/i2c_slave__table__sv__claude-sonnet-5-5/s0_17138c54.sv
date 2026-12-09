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
        S_ADDR,
        S_PTR,
        S_DATA,
        S_ACK_PRE,
        S_ACK,
        S_TX,
        S_TX_PRE,
        S_MACK
    } state_t;

    state_t state, nxt;

    // synchronizers
    logic scl_s1, scl_s2, sda_s1, sda_s2;
    // filtered
    logic scl_f, sda_f, scl_d, sda_d;
    logic [2:0] scl_cnt, sda_cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s1 <= 1'b1; scl_s2 <= 1'b1;
            sda_s1 <= 1'b1; sda_s2 <= 1'b1;
            scl_f <= 1'b1; sda_f <= 1'b1;
            scl_d <= 1'b1; sda_d <= 1'b1;
            scl_cnt <= 3'd0; sda_cnt <= 3'd0;
        end else begin
            scl_s1 <= scl;   scl_s2 <= scl_s1;
            sda_s1 <= sda_i; sda_s2 <= sda_s1;
            scl_d <= scl_f;
            sda_d <= sda_f;
            if (scl_s2 == scl_f) scl_cnt <= 3'd0;
            else if (scl_cnt == 3'd4) begin
                scl_cnt <= 3'd0;
                scl_f <= scl_s2;
            end else scl_cnt <= scl_cnt + 3'd1;
            if (sda_s2 == sda_f) sda_cnt <= 3'd0;
            else if (sda_cnt == 3'd4) begin
                sda_cnt <= 3'd0;
                sda_f <= sda_s2;
            end else sda_cnt <= sda_cnt + 3'd1;
        end
    end

    logic scl_rise, scl_fall, start_c, stop_c;
    always_comb begin
        scl_rise = scl_f & ~scl_d;
        scl_fall = ~scl_f & scl_d;
        start_c  = scl_f & scl_d & sda_d & ~sda_f;
        stop_c   = scl_f & scl_d & ~sda_d & sda_f;
    end

    logic [7:0] ptr;
    logic [7:0] sh;
    logic [7:0] txb;
    logic [2:0] cnt;
    logic       rd;

    logic [7:0] rdval;
    always_comb begin
        case (ptr)
            8'd0: rdval = reg0_o;
            8'd1: rdval = reg1_o;
            8'd2: rdval = reg2_o;
            8'd3: rdval = reg3_o;
            8'd4: rdval = reg4_i;
            8'd5: rdval = reg5_i;
            8'd6: rdval = reg6_i;
            8'd7: rdval = reg7_i;
            default: rdval = 8'h00;
        endcase
    end

    logic [7:0] rxbyte;
    always_comb rxbyte = {sh[6:0], sda_f};

    always_ff @(posedge clk) begin
        if (rst) begin
            state <= S_IDLE;
            nxt   <= S_IDLE;
            sda_o <= 1'b1;
            ptr   <= 8'd0;
            sh    <= 8'd0;
            txb   <= 8'd0;
            cnt   <= 3'd0;
            rd    <= 1'b0;
            reg0_o <= 8'd0;
            reg1_o <= 8'd0;
            reg2_o <= 8'd0;
            reg3_o <= 8'd0;
        end else begin
            if (start_c) begin
                state <= S_ADDR;
                cnt   <= 3'd0;
                sda_o <= 1'b1;
            end else if (stop_c) begin
                state <= S_IDLE;
                sda_o <= 1'b1;
            end else begin
                case (state)
                    S_ADDR, S_PTR, S_DATA: begin
                        if (scl_rise) begin
                            sh <= rxbyte;
                            if (cnt == 3'd7) begin
                                cnt <= 3'd0;
                                if (state == S_ADDR) begin
                                    if (rxbyte[7:1] == 7'h3C) begin
                                        rd    <= rxbyte[0];
                                        nxt   <= rxbyte[0] ? S_TX : S_PTR;
                                        state <= S_ACK_PRE;
                                    end else begin
                                        state <= S_IDLE;
                                    end
                                end else if (state == S_PTR) begin
                                    ptr   <= rxbyte;
                                    nxt   <= S_DATA;
                                    state <= S_ACK_PRE;
                                end else begin
                                    case (ptr)
                                        8'd0: reg0_o <= rxbyte;
                                        8'd1: reg1_o <= rxbyte;
                                        8'd2: reg2_o <= rxbyte;
                                        8'd3: reg3_o <= rxbyte;
                                        default: ;
                                    endcase
                                    ptr   <= ptr + 8'd1;
                                    nxt   <= S_DATA;
                                    state <= S_ACK_PRE;
                                end
                            end else begin
                                cnt <= cnt + 3'd1;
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
                            cnt <= 3'd0;
                            if (nxt == S_TX) begin
                                txb   <= rdval;
                                sda_o <= rdval[7];
                                ptr   <= ptr + 8'd1;
                                cnt   <= 3'd7;
                                state <= S_TX;
                            end else begin
                                sda_o <= 1'b1;
                                state <= nxt;
                            end
                        end
                    end
                    S_TX: begin
                        if (scl_fall) begin
                            if (cnt == 3'd0) begin
                                sda_o <= 1'b1;
                                state <= S_MACK;
                            end else begin
                                cnt   <= cnt - 3'd1;
                                sda_o <= txb[cnt - 3'd1];
                            end
                        end
                    end
                    S_MACK: begin
                        if (scl_rise) begin
                            if (!sda_f) state <= S_TX_PRE;
                            else        state <= S_IDLE;
                        end
                    end
                    S_TX_PRE: begin
                        if (scl_fall) begin
                            txb   <= rdval;
                            sda_o <= rdval[7];
                            ptr   <= ptr + 8'd1;
                            cnt   <= 3'd7;
                            state <= S_TX;
                        end
                    end
                    default: begin
                        sda_o <= 1'b1;
                    end
                endcase
            end
        end
    end

endmodule
