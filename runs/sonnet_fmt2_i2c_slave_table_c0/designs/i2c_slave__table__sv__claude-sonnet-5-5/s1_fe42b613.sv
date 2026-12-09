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
        S_IDLE   = 3'd0,
        S_RX     = 3'd1,
        S_RXDONE = 3'd2,
        S_ACK    = 3'd3,
        S_TX     = 3'd4,
        S_MACK   = 3'd5
    } state_t;

    state_t state;

    // synchronizers
    logic scl_s1, scl_s2, sda_s1, sda_s2;
    // glitch filter
    logic scl_f, sda_f, scl_d, sda_d;
    logic [2:0] scl_cnt, sda_cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s1 <= 1'b1; scl_s2 <= 1'b1;
            sda_s1 <= 1'b1; sda_s2 <= 1'b1;
            scl_f  <= 1'b1; sda_f  <= 1'b1;
            scl_d  <= 1'b1; sda_d  <= 1'b1;
            scl_cnt <= 3'd0; sda_cnt <= 3'd0;
        end else begin
            scl_s1 <= scl;  scl_s2 <= scl_s1;
            sda_s1 <= sda_i; sda_s2 <= sda_s1;
            scl_d <= scl_f;
            sda_d <= sda_f;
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
        scl_rise = scl_f & ~scl_d;
        scl_fall = ~scl_f & scl_d;
        start_c  = scl_f & sda_d & ~sda_f;
        stop_c   = scl_f & ~sda_d & sda_f;
    end

    logic [7:0] regs [4];
    logic [7:0] ptr;
    logic [7:0] shreg;
    logic [7:0] tx_sh;
    logic [3:0] bitcnt;
    logic       is_read, got_ptr, m_ack, addr_phase;

    assign reg0_o = regs[0];
    assign reg1_o = regs[1];
    assign reg2_o = regs[2];
    assign reg3_o = regs[3];

    logic [7:0] rd_val;
    always_comb begin
        case (ptr)
            8'd0:    rd_val = regs[0];
            8'd1:    rd_val = regs[1];
            8'd2:    rd_val = regs[2];
            8'd3:    rd_val = regs[3];
            8'd4:    rd_val = reg4_i;
            8'd5:    rd_val = reg5_i;
            8'd6:    rd_val = reg6_i;
            8'd7:    rd_val = reg7_i;
            default: rd_val = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state      <= S_IDLE;
            sda_o      <= 1'b1;
            ptr        <= 8'h00;
            shreg      <= 8'h00;
            tx_sh      <= 8'h00;
            bitcnt     <= 4'd0;
            is_read    <= 1'b0;
            got_ptr    <= 1'b0;
            m_ack      <= 1'b0;
            addr_phase <= 1'b0;
            regs[0]    <= 8'h00;
            regs[1]    <= 8'h00;
            regs[2]    <= 8'h00;
            regs[3]    <= 8'h00;
        end else begin
            if (start_c) begin
                state      <= S_RX;
                bitcnt     <= 4'd0;
                addr_phase <= 1'b1;
                got_ptr    <= 1'b0;
                // sda_o is released at the next scl fall (RX state)
            end else if (stop_c) begin
                state <= S_IDLE;
            end else begin
                case (state)
                    S_IDLE: begin
                        if (scl_fall) sda_o <= 1'b1;
                    end
                    S_RX: begin
                        if (scl_fall) sda_o <= 1'b1;
                        if (scl_rise) begin
                            shreg <= {shreg[6:0], sda_f};
                            if (bitcnt == 4'd7) begin
                                bitcnt <= 4'd0;
                                state  <= S_RXDONE;
                            end else begin
                                bitcnt <= bitcnt + 4'd1;
                            end
                        end
                    end
                    S_RXDONE: begin
                        if (scl_fall) begin
                            if (addr_phase) begin
                                if (shreg[7:1] == 7'h3C) begin
                                    addr_phase <= 1'b0;
                                    is_read    <= shreg[0];
                                    sda_o      <= 1'b0;
                                    state      <= S_ACK;
                                end else begin
                                    sda_o <= 1'b1;
                                    state <= S_IDLE;
                                end
                            end else begin
                                sda_o <= 1'b0;
                                state <= S_ACK;
                                if (!got_ptr) begin
                                    ptr     <= shreg;
                                    got_ptr <= 1'b1;
                                end else begin
                                    if (ptr < 8'd4)
                                        regs[ptr[1:0]] <= shreg;
                                    ptr <= ptr + 8'd1;
                                end
                            end
                        end
                    end
                    S_ACK: begin
                        if (scl_fall) begin
                            if (is_read) begin
                                sda_o  <= rd_val[7];
                                tx_sh  <= {rd_val[6:0], 1'b0};
                                bitcnt <= 4'd1;
                                ptr    <= ptr + 8'd1;
                                state  <= S_TX;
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
                                sda_o  <= 1'b1;
                                bitcnt <= 4'd0;
                                state  <= S_MACK;
                            end else begin
                                sda_o  <= tx_sh[7];
                                tx_sh  <= {tx_sh[6:0], 1'b0};
                                bitcnt <= bitcnt + 4'd1;
                            end
                        end
                    end
                    S_MACK: begin
                        if (scl_rise) m_ack <= ~sda_f;
                        if (scl_fall) begin
                            if (m_ack) begin
                                sda_o  <= rd_val[7];
                                tx_sh  <= {rd_val[6:0], 1'b0};
                                bitcnt <= 4'd1;
                                ptr    <= ptr + 8'd1;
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
