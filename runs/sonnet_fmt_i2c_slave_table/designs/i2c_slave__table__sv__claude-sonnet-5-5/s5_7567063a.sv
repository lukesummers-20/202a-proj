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
        ST_IDLE,
        ST_ADDR,
        ST_RXBYTE,
        ST_ACK,
        ST_TX,
        ST_MACK
    } state_t;

    state_t state;

    // synchronizers and glitch filters
    logic scl_s1, scl_s2, scl_f, scl_p;
    logic sda_s1, sda_s2, sda_f, sda_p;
    logic [2:0] scl_cnt, sda_cnt;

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
        end else begin
            scl_s1 <= scl;
            scl_s2 <= scl_s1;
            sda_s1 <= sda_i;
            sda_s2 <= sda_s1;
            scl_p  <= scl_f;
            sda_p  <= sda_f;

            if (scl_s2 == scl_f) begin
                scl_cnt <= 3'd0;
            end else if (scl_cnt == 3'd4) begin
                scl_f   <= scl_s2;
                scl_cnt <= 3'd0;
            end else begin
                scl_cnt <= scl_cnt + 3'd1;
            end

            if (sda_s2 == sda_f) begin
                sda_cnt <= 3'd0;
            end else if (sda_cnt == 3'd4) begin
                sda_f   <= sda_s2;
                sda_cnt <= 3'd0;
            end else begin
                sda_cnt <= sda_cnt + 3'd1;
            end
        end
    end

    logic scl_rise, scl_fall, start_c, stop_c;
    always_comb begin
        scl_rise = scl_f & ~scl_p;
        scl_fall = ~scl_f & scl_p;
        start_c  = scl_f & sda_p & ~sda_f;
        stop_c   = scl_f & ~sda_p & sda_f;
    end

    logic [7:0] r0, r1, r2, r3;
    logic [7:0] ptr;
    logic [7:0] sh;
    logic [3:0] cnt;
    logic       is_read;
    logic       got_ptr;
    logic       mnack;

    assign reg0_o = r0;
    assign reg1_o = r1;
    assign reg2_o = r2;
    assign reg3_o = r3;

    logic [7:0] rdata;
    always_comb begin
        case (ptr)
            8'd0:    rdata = r0;
            8'd1:    rdata = r1;
            8'd2:    rdata = r2;
            8'd3:    rdata = r3;
            8'd4:    rdata = reg4_i;
            8'd5:    rdata = reg5_i;
            8'd6:    rdata = reg6_i;
            8'd7:    rdata = reg7_i;
            default: rdata = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state   <= ST_IDLE;
            sda_o   <= 1'b1;
            r0      <= 8'h00;
            r1      <= 8'h00;
            r2      <= 8'h00;
            r3      <= 8'h00;
            ptr     <= 8'h00;
            sh      <= 8'h00;
            cnt     <= 4'd0;
            is_read <= 1'b0;
            got_ptr <= 1'b0;
            mnack   <= 1'b0;
        end else begin
            if (start_c) begin
                state   <= ST_ADDR;
                cnt     <= 4'd0;
                sda_o   <= 1'b1;
                got_ptr <= 1'b0;
            end else if (stop_c) begin
                state <= ST_IDLE;
                sda_o <= 1'b1;
            end else if (scl_rise) begin
                case (state)
                    ST_ADDR, ST_RXBYTE: begin
                        if (cnt < 4'd8) begin
                            sh  <= {sh[6:0], sda_f};
                            cnt <= cnt + 4'd1;
                        end
                    end
                    ST_MACK: begin
                        mnack <= sda_f;
                    end
                    default: ;
                endcase
            end else if (scl_fall) begin
                case (state)
                    ST_ADDR: begin
                        if (cnt == 4'd8) begin
                            if (sh[7:1] == 7'h3C) begin
                                is_read <= sh[0];
                                got_ptr <= 1'b0;
                                state   <= ST_ACK;
                                sda_o   <= 1'b0;
                            end else begin
                                state <= ST_IDLE;
                                sda_o <= 1'b1;
                            end
                        end
                    end
                    ST_RXBYTE: begin
                        if (cnt == 4'd8) begin
                            if (!got_ptr) begin
                                ptr     <= sh;
                                got_ptr <= 1'b1;
                            end else begin
                                case (ptr)
                                    8'd0: r0 <= sh;
                                    8'd1: r1 <= sh;
                                    8'd2: r2 <= sh;
                                    8'd3: r3 <= sh;
                                    default: ;
                                endcase
                                ptr <= ptr + 8'd1;
                            end
                            state <= ST_ACK;
                            sda_o <= 1'b0;
                        end
                    end
                    ST_ACK: begin
                        if (is_read) begin
                            sh    <= {rdata[6:0], 1'b0};
                            sda_o <= rdata[7];
                            ptr   <= ptr + 8'd1;
                            cnt   <= 4'd1;
                            state <= ST_TX;
                        end else begin
                            sda_o <= 1'b1;
                            cnt   <= 4'd0;
                            state <= ST_RXBYTE;
                        end
                    end
                    ST_TX: begin
                        if (cnt < 4'd8) begin
                            sda_o <= sh[7];
                            sh    <= {sh[6:0], 1'b0};
                            cnt   <= cnt + 4'd1;
                        end else begin
                            sda_o <= 1'b1;
                            state <= ST_MACK;
                        end
                    end
                    ST_MACK: begin
                        if (mnack) begin
                            sda_o <= 1'b1;
                            state <= ST_IDLE;
                        end else begin
                            sh    <= {rdata[6:0], 1'b0};
                            sda_o <= rdata[7];
                            ptr   <= ptr + 8'd1;
                            cnt   <= 4'd1;
                            state <= ST_TX;
                        end
                    end
                    default: ;
                endcase
            end
        end
    end

endmodule
