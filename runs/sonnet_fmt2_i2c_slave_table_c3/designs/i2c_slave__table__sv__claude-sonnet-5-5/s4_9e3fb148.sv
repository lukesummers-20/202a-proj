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
        S_ADDR_PRE,
        S_ADDR_ACK,
        S_WR_BYTE,
        S_WR_PRE,
        S_WR_ACK,
        S_RD_DATA,
        S_RD_REL,
        S_RD_ACKW,
        S_RD_NEXT
    } state_t;

    state_t state;

    // synchronizers and glitch filters
    logic scl_s1, scl_s2, sda_s1, sda_s2;
    logic scl_f, sda_f, scl_p, sda_p;
    logic [2:0] scl_cnt, sda_cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s1 <= 1'b1; scl_s2 <= 1'b1;
            sda_s1 <= 1'b1; sda_s2 <= 1'b1;
            scl_f <= 1'b1; sda_f <= 1'b1;
            scl_p <= 1'b1; sda_p <= 1'b1;
            scl_cnt <= 3'd0; sda_cnt <= 3'd0;
        end else begin
            scl_s1 <= scl;  scl_s2 <= scl_s1;
            sda_s1 <= sda_i; sda_s2 <= sda_s1;
            scl_p <= scl_f;
            sda_p <= sda_f;
            if (scl_s2 == scl_f) begin
                scl_cnt <= 3'd0;
            end else if (scl_cnt == 3'd5) begin
                scl_cnt <= 3'd0;
                scl_f <= scl_s2;
            end else begin
                scl_cnt <= scl_cnt + 3'd1;
            end
            if (sda_s2 == sda_f) begin
                sda_cnt <= 3'd0;
            end else if (sda_cnt == 3'd5) begin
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
        start_c  = scl_f & scl_p & ~sda_f & sda_p;
        stop_c   = scl_f & scl_p & sda_f & ~sda_p;
    end

    logic [7:0] regs [0:3];
    logic [7:0] ptr;
    logic [7:0] rx, tx;
    logic [3:0] cnt;
    logic       rw;       // 1 = read
    logic       got_ptr;

    logic [7:0] rdval;
    always_comb begin
        case (ptr)
            8'd0: rdval = regs[0];
            8'd1: rdval = regs[1];
            8'd2: rdval = regs[2];
            8'd3: rdval = regs[3];
            8'd4: rdval = reg4_i;
            8'd5: rdval = reg5_i;
            8'd6: rdval = reg6_i;
            8'd7: rdval = reg7_i;
            default: rdval = 8'h00;
        endcase
    end

    assign reg0_o = regs[0];
    assign reg1_o = regs[1];
    assign reg2_o = regs[2];
    assign reg3_o = regs[3];

    logic [7:0] rx_next;
    always_comb rx_next = {rx[6:0], sda_f};

    always_ff @(posedge clk) begin
        if (rst) begin
            state   <= S_IDLE;
            sda_o   <= 1'b1;
            regs[0] <= 8'h00;
            regs[1] <= 8'h00;
            regs[2] <= 8'h00;
            regs[3] <= 8'h00;
            ptr     <= 8'h00;
            rx      <= 8'h00;
            tx      <= 8'h00;
            cnt     <= 4'd0;
            rw      <= 1'b0;
            got_ptr <= 1'b0;
        end else begin
            if (start_c) begin
                state   <= S_ADDR;
                cnt     <= 4'd0;
                got_ptr <= 1'b0;
                sda_o   <= 1'b1;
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
                            rx <= rx_next;
                            if (cnt == 4'd7) begin
                                cnt <= 4'd0;
                                if (rx_next[7:1] == 7'h3C) begin
                                    rw    <= rx_next[0];
                                    state <= S_ADDR_PRE;
                                end else begin
                                    state <= S_IDLE;
                                end
                            end else begin
                                cnt <= cnt + 4'd1;
                            end
                        end
                    end
                    S_ADDR_PRE: begin
                        if (scl_fall) begin
                            sda_o <= 1'b0;
                            state <= S_ADDR_ACK;
                        end
                    end
                    S_ADDR_ACK: begin
                        if (scl_fall) begin
                            if (rw) begin
                                sda_o <= rdval[7];
                                tx    <= {rdval[6:0], 1'b0};
                                cnt   <= 4'd0;
                                state <= S_RD_DATA;
                            end else begin
                                sda_o <= 1'b1;
                                cnt   <= 4'd0;
                                state <= S_WR_BYTE;
                            end
                        end
                    end
                    S_WR_BYTE: begin
                        if (scl_rise) begin
                            rx <= rx_next;
                            if (cnt == 4'd7) begin
                                cnt   <= 4'd0;
                                state <= S_WR_PRE;
                            end else begin
                                cnt <= cnt + 4'd1;
                            end
                        end
                    end
                    S_WR_PRE: begin
                        if (scl_fall) begin
                            sda_o <= 1'b0;
                            state <= S_WR_ACK;
                            if (!got_ptr) begin
                                ptr     <= rx;
                                got_ptr <= 1'b1;
                            end else begin
                                if (ptr[7:2] == 6'd0)
                                    regs[ptr[1:0]] <= rx;
                                ptr <= ptr + 8'd1;
                            end
                        end
                    end
                    S_WR_ACK: begin
                        if (scl_fall) begin
                            sda_o <= 1'b1;
                            cnt   <= 4'd0;
                            state <= S_WR_BYTE;
                        end
                    end
                    S_RD_DATA: begin
                        if (scl_rise) begin
                            if (cnt == 4'd7) begin
                                ptr   <= ptr + 8'd1;
                                state <= S_RD_REL;
                            end else begin
                                cnt <= cnt + 4'd1;
                            end
                        end else if (scl_fall) begin
                            sda_o <= tx[7];
                            tx    <= {tx[6:0], 1'b0};
                        end
                    end
                    S_RD_REL: begin
                        if (scl_fall) begin
                            sda_o <= 1'b1;
                            state <= S_RD_ACKW;
                        end
                    end
                    S_RD_ACKW: begin
                        if (scl_rise) begin
                            if (!sda_f) state <= S_RD_NEXT;
                            else        state <= S_IDLE;
                        end
                    end
                    S_RD_NEXT: begin
                        if (scl_fall) begin
                            sda_o <= rdval[7];
                            tx    <= {rdval[6:0], 1'b0};
                            cnt   <= 4'd0;
                            state <= S_RD_DATA;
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
