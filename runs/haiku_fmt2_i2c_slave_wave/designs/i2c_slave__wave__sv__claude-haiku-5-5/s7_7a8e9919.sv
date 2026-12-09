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

    // Synchronizers and glitch filters
    logic scl_s1, scl_s2, sda_s1, sda_s2;
    logic scl_f, sda_f, scl_p, sda_p;
    logic [2:0] scl_cnt, sda_cnt;

    typedef enum logic [1:0] {ST_IDLE, ST_ADDR, ST_RX, ST_TX} state_t;
    state_t state;

    logic [3:0] bitcnt;
    logic [7:0] sh, tx, ptr;
    logic       first, nack;
    logic       match, scl_rise, scl_fall, start_c, stop_c;

    function automatic logic [7:0] rd(input logic [7:0] a);
        case (a)
            8'd0:    rd = reg0_o;
            8'd1:    rd = reg1_o;
            8'd2:    rd = reg2_o;
            8'd3:    rd = reg3_o;
            8'd4:    rd = reg4_i;
            8'd5:    rd = reg5_i;
            8'd6:    rd = reg6_i;
            8'd7:    rd = reg7_i;
            default: rd = 8'h00;
        endcase
    endfunction

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s1  <= 1'b1;
            scl_s2  <= 1'b1;
            sda_s1  <= 1'b1;
            sda_s2  <= 1'b1;
            scl_f   <= 1'b1;
            sda_f   <= 1'b1;
            scl_p   <= 1'b1;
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

            // scl filter: level change accepted after 5 consecutive differing samples
            if (scl_s2 == scl_f) begin
                scl_cnt <= 3'd0;
            end else if (scl_cnt == 3'd4) begin
                scl_f   <= scl_s2;
                scl_cnt <= 3'd0;
            end else begin
                scl_cnt <= scl_cnt + 3'd1;
            end

            // sda filter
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

    always_comb begin
        scl_rise = scl_f & ~scl_p;
        scl_fall = ~scl_f & scl_p;
        start_c  = sda_p & ~sda_f & scl_f;
        stop_c   = ~sda_p & sda_f & scl_f;
        match    = (sh[7:1] == 7'h3C);
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state  <= ST_IDLE;
            bitcnt <= 4'd0;
            sh     <= 8'h00;
            tx     <= 8'h00;
            ptr    <= 8'h00;
            first  <= 1'b0;
            nack   <= 1'b0;
            sda_o  <= 1'b1;
            reg0_o <= 8'h00;
            reg1_o <= 8'h00;
            reg2_o <= 8'h00;
            reg3_o <= 8'h00;
        end else if (start_c) begin
            state  <= ST_ADDR;
            bitcnt <= 4'd0;
            sda_o  <= 1'b1;
        end else if (stop_c) begin
            state  <= ST_IDLE;
            bitcnt <= 4'd0;
            sda_o  <= 1'b1;
        end else begin
            case (state)
                ST_IDLE: begin
                    // ignore everything until next START
                end

                ST_ADDR, ST_RX, ST_TX: begin
                    if (scl_rise) begin
                        if (bitcnt < 4'd8) begin
                            bitcnt <= bitcnt + 4'd1;
                            if (state != ST_TX)
                                sh <= {sh[6:0], sda_f};
                        end else if (bitcnt == 4'd8) begin
                            bitcnt <= 4'd9;
                            if (state == ST_TX)
                                nack <= sda_f;
                        end
                    end else if (scl_fall) begin
                        case (state)
                            ST_ADDR: begin
                                if (bitcnt == 4'd8) begin
                                    sda_o <= ~match;
                                end else if (bitcnt == 4'd9) begin
                                    if (match) begin
                                        bitcnt <= 4'd0;
                                        if (sh[0]) begin
                                            state <= ST_TX;
                                            tx    <= rd(ptr);
                                            sda_o <= rd(ptr)[7];
                                        end else begin
                                            state <= ST_RX;
                                            first <= 1'b1;
                                            sda_o <= 1'b1;
                                        end
                                    end else begin
                                        state  <= ST_IDLE;
                                        sda_o  <= 1'b1;
                                    end
                                end
                            end

                            ST_RX: begin
                                if (bitcnt == 4'd8) begin
                                    sda_o <= 1'b0;
                                end else if (bitcnt == 4'd9) begin
                                    sda_o  <= 1'b1;
                                    bitcnt <= 4'd0;
                                    if (first) begin
                                        ptr   <= sh;
                                        first <= 1'b0;
                                    end else begin
                                        case (ptr)
                                            8'd0: reg0_o <= sh;
                                            8'd1: reg1_o <= sh;
                                            8'd2: reg2_o <= sh;
                                            8'd3: reg3_o <= sh;
                                            default: ;
                                        endcase
                                        ptr <= ptr + 8'd1;
                                    end
                                end
                            end

                            ST_TX: begin
                                if (bitcnt == 4'd8) begin
                                    sda_o <= 1'b1;
                                end else if (bitcnt == 4'd9) begin
                                    ptr    <= ptr + 8'd1;
                                    bitcnt <= 4'd0;
                                    if (nack) begin
                                        state <= ST_IDLE;
                                        sda_o <= 1'b1;
                                    end else begin
                                        tx    <= rd(ptr + 8'd1);
                                        sda_o <= rd(ptr + 8'd1)[7];
                                    end
                                end else if (bitcnt != 4'd0) begin
                                    sda_o <= tx[3'd7 - bitcnt[2:0]];
                                end
                            end

                            default: ;
                        endcase
                    end
                end

                default: state <= ST_IDLE;
            endcase
        end
    end

endmodule
