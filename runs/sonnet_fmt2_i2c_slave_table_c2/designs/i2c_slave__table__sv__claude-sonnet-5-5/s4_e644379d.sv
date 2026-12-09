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

    typedef enum logic [2:0] {S_IGNORE, S_RX, S_RXEND, S_ACKOUT, S_TX, S_ACKIN} state_t;
    typedef enum logic [1:0] {K_ADDR, K_PTR, K_WDATA} kind_t;

    state_t state;
    kind_t  kind;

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
            scl_cnt <= '0;  sda_cnt <= '0;
        end else begin
            scl_s1 <= scl;   scl_s2 <= scl_s1;
            sda_s1 <= sda_i; sda_s2 <= sda_s1;
            scl_p  <= scl_f; sda_p  <= sda_f;

            if (scl_s2 == scl_f) scl_cnt <= '0;
            else if (scl_cnt == 3'd4) begin
                scl_f   <= scl_s2;
                scl_cnt <= '0;
            end else scl_cnt <= scl_cnt + 3'd1;

            if (sda_s2 == sda_f) sda_cnt <= '0;
            else if (sda_cnt == 3'd4) begin
                sda_f   <= sda_s2;
                sda_cnt <= '0;
            end else sda_cnt <= sda_cnt + 3'd1;
        end
    end

    logic scl_rise, scl_fall, start_c, stop_c;
    always_comb begin
        scl_rise = scl_f & ~scl_p;
        scl_fall = ~scl_f & scl_p;
        start_c  = scl_f & scl_p & sda_p & ~sda_f;
        stop_c   = scl_f & scl_p & ~sda_p & sda_f;
    end

    logic [7:0] regs [4];
    logic [7:0] ptr;
    logic [7:0] shreg;
    logic [2:0] bitcnt;
    logic       is_read;
    logic       m_ack;

    assign reg0_o = regs[0];
    assign reg1_o = regs[1];
    assign reg2_o = regs[2];
    assign reg3_o = regs[3];

    logic [7:0] rdval;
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
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state   <= S_IGNORE;
            kind    <= K_ADDR;
            sda_o   <= 1'b1;
            regs[0] <= 8'h00;
            regs[1] <= 8'h00;
            regs[2] <= 8'h00;
            regs[3] <= 8'h00;
            ptr     <= 8'h00;
            shreg   <= 8'h00;
            bitcnt  <= 3'd0;
            is_read <= 1'b0;
            m_ack   <= 1'b0;
        end else begin
            case (state)
                S_IGNORE: sda_o <= 1'b1;

                S_RX: begin
                    if (scl_rise) begin
                        shreg <= {shreg[6:0], sda_f};
                        if (bitcnt == 3'd7) state <= S_RXEND;
                        else bitcnt <= bitcnt + 3'd1;
                    end
                end

                S_RXEND: begin
                    if (scl_fall) begin
                        case (kind)
                            K_ADDR: begin
                                if (shreg[7:1] == 7'h3C) begin
                                    sda_o   <= 1'b0;
                                    is_read <= shreg[0];
                                    kind    <= K_PTR;
                                    state   <= S_ACKOUT;
                                end else begin
                                    sda_o <= 1'b1;
                                    state <= S_IGNORE;
                                end
                            end
                            K_PTR: begin
                                sda_o <= 1'b0;
                                ptr   <= shreg;
                                kind  <= K_WDATA;
                                state <= S_ACKOUT;
                            end
                            default: begin
                                sda_o <= 1'b0;
                                if (ptr < 8'd4) regs[ptr[1:0]] <= shreg;
                                ptr   <= ptr + 8'd1;
                                state <= S_ACKOUT;
                            end
                        endcase
                    end
                end

                S_ACKOUT: begin
                    if (scl_fall) begin
                        if (is_read) begin
                            shreg  <= rdval;
                            sda_o  <= rdval[7];
                            ptr    <= ptr + 8'd1;
                            bitcnt <= 3'd0;
                            state  <= S_TX;
                        end else begin
                            sda_o  <= 1'b1;
                            bitcnt <= 3'd0;
                            state  <= S_RX;
                        end
                    end
                end

                S_TX: begin
                    if (scl_fall) begin
                        if (bitcnt == 3'd7) begin
                            sda_o <= 1'b1;
                            m_ack <= 1'b0;
                            state <= S_ACKIN;
                        end else begin
                            shreg  <= {shreg[6:0], 1'b0};
                            sda_o  <= shreg[6];
                            bitcnt <= bitcnt + 3'd1;
                        end
                    end
                end

                S_ACKIN: begin
                    sda_o <= 1'b1;
                    if (scl_rise) m_ack <= ~sda_f;
                    if (scl_fall) begin
                        if (m_ack) begin
                            shreg  <= rdval;
                            sda_o  <= rdval[7];
                            ptr    <= ptr + 8'd1;
                            bitcnt <= 3'd0;
                            state  <= S_TX;
                        end else begin
                            sda_o <= 1'b1;
                            state <= S_IGNORE;
                        end
                    end
                end

                default: begin
                    state <= S_IGNORE;
                    sda_o <= 1'b1;
                end
            endcase

            // START / STOP override everything
            if (stop_c) begin
                state <= S_IGNORE;
                sda_o <= 1'b1;
            end
            if (start_c) begin
                state  <= S_RX;
                kind   <= K_ADDR;
                bitcnt <= 3'd0;
                sda_o  <= 1'b1;
            end
        end
    end

endmodule
