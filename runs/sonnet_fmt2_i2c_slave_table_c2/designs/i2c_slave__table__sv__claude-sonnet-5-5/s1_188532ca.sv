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
        S_IGN   = 3'd0,
        S_RX    = 3'd1,
        S_ACKW  = 3'd2,
        S_ACK   = 3'd3,
        S_TX    = 3'd4,
        S_MACK  = 3'd5,
        S_MWAIT = 3'd6
    } state_t;

    state_t state;

    // synchronizers + glitch filters
    logic scl_s1, scl_s2, scl_f, scl_p;
    logic sda_s1, sda_s2, sda_f, sda_p;
    logic [2:0] scl_cnt, sda_cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s1 <= 1'b1; scl_s2 <= 1'b1; scl_f <= 1'b1; scl_p <= 1'b1;
            sda_s1 <= 1'b1; sda_s2 <= 1'b1; sda_f <= 1'b1; sda_p <= 1'b1;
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
            end else if (scl_cnt == 3'd5) begin
                scl_f   <= scl_s2;
                scl_cnt <= 3'd0;
            end else begin
                scl_cnt <= scl_cnt + 3'd1;
            end

            if (sda_s2 == sda_f) begin
                sda_cnt <= 3'd0;
            end else if (sda_cnt == 3'd5) begin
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
        start_c  = scl_f & scl_p & ~sda_f & sda_p;
        stop_c   = scl_f & scl_p & sda_f & ~sda_p;
    end

    // registers
    logic [7:0] regs [0:3];
    logic [7:0] ptr;
    logic [7:0] sh;
    logic [7:0] tx;
    logic [3:0] cnt;
    logic       is_addr, got_ptr, rw, mack;

    logic [7:0] rdval;
    logic [7:0] rx_byte;

    always_comb begin
        case (ptr)
            8'd0:    rdval = regs[0];
            8'd1:    rdval = regs[1];
            8'd2:    rdval = regs[2];
            8'd3:    rdval = regs[3];
            8'd4:    rdval = reg4_i;
            8'd5:    rdval = reg5_i;
            8'd6:    rdval = reg6_i;
            8'd7:    rdval = reg7_i;
            default: rdval = 8'h00;
        endcase
        rx_byte = {sh[6:0], sda_f};
    end

    assign reg0_o = regs[0];
    assign reg1_o = regs[1];
    assign reg2_o = regs[2];
    assign reg3_o = regs[3];

    always_ff @(posedge clk) begin
        if (rst) begin
            state   <= S_IGN;
            sda_o   <= 1'b1;
            regs[0] <= 8'h00;
            regs[1] <= 8'h00;
            regs[2] <= 8'h00;
            regs[3] <= 8'h00;
            ptr     <= 8'h00;
            sh      <= 8'h00;
            tx      <= 8'h00;
            cnt     <= 4'd0;
            is_addr <= 1'b0;
            got_ptr <= 1'b0;
            rw      <= 1'b0;
            mack    <= 1'b0;
        end else begin
            if (start_c) begin
                state   <= S_RX;
                cnt     <= 4'd0;
                is_addr <= 1'b1;
                got_ptr <= 1'b0;
                rw      <= 1'b0;
                sda_o   <= 1'b1;
            end else if (stop_c) begin
                state <= S_IGN;
                sda_o <= 1'b1;
            end else begin
                case (state)
                    S_IGN: begin
                        sda_o <= 1'b1;
                    end

                    S_RX: begin
                        if (scl_rise) begin
                            if (cnt != 4'd7) begin
                                sh  <= {sh[6:0], sda_f};
                                cnt <= cnt + 4'd1;
                            end else begin
                                cnt <= 4'd0;
                                if (is_addr) begin
                                    if (rx_byte[7:1] == 7'h3C) begin
                                        rw      <= rx_byte[0];
                                        is_addr <= 1'b0;
                                        state   <= S_ACKW;
                                    end else begin
                                        state <= S_IGN;
                                    end
                                end else if (!got_ptr) begin
                                    ptr     <= rx_byte;
                                    got_ptr <= 1'b1;
                                    state   <= S_ACKW;
                                end else begin
                                    if (ptr[7:2] == 6'd0)
                                        regs[ptr[1:0]] <= rx_byte;
                                    ptr   <= ptr + 8'd1;
                                    state <= S_ACKW;
                                end
                            end
                        end
                    end

                    S_ACKW: begin
                        if (scl_fall) begin
                            sda_o <= 1'b0;
                            state <= S_ACK;
                        end
                    end

                    S_ACK: begin
                        if (scl_fall) begin
                            cnt <= 4'd0;
                            if (rw) begin
                                tx    <= rdval;
                                sda_o <= rdval[7];
                                state <= S_TX;
                            end else begin
                                sda_o <= 1'b1;
                                state <= S_RX;
                            end
                        end
                    end

                    S_TX: begin
                        if (scl_rise) begin
                            cnt <= cnt + 4'd1;
                            if (cnt == 4'd7)
                                ptr <= ptr + 8'd1;
                        end else if (scl_fall) begin
                            if (cnt == 4'd8) begin
                                sda_o <= 1'b1;
                                cnt   <= 4'd0;
                                state <= S_MACK;
                            end else begin
                                sda_o <= tx[~cnt[2:0]];
                            end
                        end
                    end

                    S_MACK: begin
                        if (scl_rise) begin
                            mack  <= ~sda_f;
                            state <= S_MWAIT;
                        end
                    end

                    S_MWAIT: begin
                        if (scl_fall) begin
                            if (mack) begin
                                tx    <= rdval;
                                sda_o <= rdval[7];
                                cnt   <= 4'd0;
                                state <= S_TX;
                            end else begin
                                sda_o <= 1'b1;
                                state <= S_IGN;
                            end
                        end
                    end

                    default: begin
                        state <= S_IGN;
                        sda_o <= 1'b1;
                    end
                endcase
            end
        end
    end

endmodule
