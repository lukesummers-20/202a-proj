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
        S_ACK_PRE,
        S_ACK,
        S_WR,
        S_RD,
        S_RACK,
        S_RACK2
    } state_t;

    state_t state;

    // synchronizers and glitch filters
    logic scl_s1, scl_s2, scl_f, scl_p;
    logic sda_s1, sda_s2, sda_f, sda_p;
    logic [2:0] scl_cnt, sda_cnt;

    logic [7:0] shift;
    logic [7:0] tx;
    logic [3:0] cnt;
    logic [7:0] ptr;
    logic       rw;
    logic       first;

    logic scl_rise, scl_fall, start_c, stop_c;
    logic [7:0] rdata;
    logic [7:0] rbyte;

    assign scl_rise = scl_f & ~scl_p;
    assign scl_fall = ~scl_f & scl_p;
    assign start_c  = scl_f & sda_p & ~sda_f;
    assign stop_c   = scl_f & ~sda_p & sda_f;
    assign rbyte    = {shift[6:0], sda_f};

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
            scl_s1  <= 1'b1;
            scl_s2  <= 1'b1;
            scl_f   <= 1'b1;
            scl_p   <= 1'b1;
            sda_s1  <= 1'b1;
            sda_s2  <= 1'b1;
            sda_f   <= 1'b1;
            sda_p   <= 1'b1;
            scl_cnt <= 3'd0;
            sda_cnt <= 3'd0;
            state   <= S_IDLE;
            sda_o   <= 1'b1;
            shift   <= 8'h00;
            tx      <= 8'h00;
            cnt     <= 4'd0;
            ptr     <= 8'h00;
            rw      <= 1'b0;
            first   <= 1'b0;
            reg0_o  <= 8'h00;
            reg1_o  <= 8'h00;
            reg2_o  <= 8'h00;
            reg3_o  <= 8'h00;
        end else begin
            // synchronize
            scl_s1 <= scl;
            scl_s2 <= scl_s1;
            sda_s1 <= sda_i;
            sda_s2 <= sda_s1;
            scl_p  <= scl_f;
            sda_p  <= sda_f;

            // glitch filters: input must differ for 6 consecutive cycles
            if (scl_s2 != scl_f) begin
                if (scl_cnt == 3'd5) begin
                    scl_f   <= scl_s2;
                    scl_cnt <= 3'd0;
                end else begin
                    scl_cnt <= scl_cnt + 3'd1;
                end
            end else begin
                scl_cnt <= 3'd0;
            end

            if (sda_s2 != sda_f) begin
                if (sda_cnt == 3'd5) begin
                    sda_f   <= sda_s2;
                    sda_cnt <= 3'd0;
                end else begin
                    sda_cnt <= sda_cnt + 3'd1;
                end
            end else begin
                sda_cnt <= 3'd0;
            end

            // protocol
            if (start_c) begin
                state <= S_ADDR;
                cnt   <= 4'd0;
                sda_o <= 1'b1;
            end else if (stop_c) begin
                state <= S_IDLE;
                sda_o <= 1'b1;
            end else begin
                case (state)
                    S_IDLE: begin
                        sda_o <= 1'b1;
                    end

                    S_ADDR: begin
                        if (scl_rise) begin
                            shift <= {shift[6:0], sda_f};
                            if (cnt == 4'd7) begin
                                if (shift[6:0] == 7'h3C) begin
                                    rw    <= sda_f;
                                    first <= ~sda_f;
                                    state <= S_ACK_PRE;
                                end else begin
                                    state <= S_IDLE;
                                end
                            end else begin
                                cnt <= cnt + 4'd1;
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
                            cnt <= 4'd0;
                            if (rw) begin
                                tx    <= rdata;
                                sda_o <= rdata[7];
                                state <= S_RD;
                            end else begin
                                sda_o <= 1'b1;
                                state <= S_WR;
                            end
                        end
                    end

                    S_WR: begin
                        if (scl_rise) begin
                            shift <= {shift[6:0], sda_f};
                            if (cnt == 4'd7) begin
                                if (first) begin
                                    ptr   <= rbyte;
                                    first <= 1'b0;
                                end else begin
                                    case (ptr)
                                        8'd0:    reg0_o <= rbyte;
                                        8'd1:    reg1_o <= rbyte;
                                        8'd2:    reg2_o <= rbyte;
                                        8'd3:    reg3_o <= rbyte;
                                        default: ;
                                    endcase
                                    ptr <= ptr + 8'd1;
                                end
                                state <= S_ACK_PRE;
                            end else begin
                                cnt <= cnt + 4'd1;
                            end
                        end
                    end

                    S_RD: begin
                        if (scl_rise) begin
                            cnt <= cnt + 4'd1;
                            if (cnt == 4'd7) begin
                                ptr <= ptr + 8'd1;
                            end
                        end else if (scl_fall) begin
                            if (cnt == 4'd8) begin
                                sda_o <= 1'b1;
                                state <= S_RACK;
                            end else begin
                                sda_o <= tx[~cnt[2:0]];
                            end
                        end
                    end

                    S_RACK: begin
                        if (scl_rise) begin
                            if (!sda_f) begin
                                state <= S_RACK2;
                            end else begin
                                state <= S_IDLE;
                            end
                        end
                    end

                    S_RACK2: begin
                        if (scl_fall) begin
                            tx    <= rdata;
                            sda_o <= rdata[7];
                            cnt   <= 4'd0;
                            state <= S_RD;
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
