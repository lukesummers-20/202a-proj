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

    // ------------------------------------------------------------------
    // Synchronizers + glitch filters
    // ------------------------------------------------------------------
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
            scl_s1 <= scl;    scl_s2 <= scl_s1;
            sda_s1 <= sda_i;  sda_s2 <= sda_s1;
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
        start_c  = scl_f & ~sda_f & sda_p;
        stop_c   = scl_f & sda_f & ~sda_p;
    end

    // ------------------------------------------------------------------
    // Protocol FSM
    // ------------------------------------------------------------------
    typedef enum logic [3:0] {IGN, RX, ACKW, ACKD, TX, TXEND, MACK, MACKW} state_t;
    typedef enum logic [1:0] {K_ADDR, K_PTR, K_DATA} kind_t;

    state_t     state;
    kind_t      kind;
    logic [2:0] bitcnt;
    logic [7:0] sh, tx, ptr;
    logic       rw;
    logic [7:0] r0, r1, r2, r3;

    assign reg0_o = r0;
    assign reg1_o = r1;
    assign reg2_o = r2;
    assign reg3_o = r3;

    logic [7:0] rdval;
    always_comb begin
        case (ptr)
            8'd0:    rdval = r0;
            8'd1:    rdval = r1;
            8'd2:    rdval = r2;
            8'd3:    rdval = r3;
            8'd4:    rdval = reg4_i;
            8'd5:    rdval = reg5_i;
            8'd6:    rdval = reg6_i;
            8'd7:    rdval = reg7_i;
            default: rdval = 8'h00;
        endcase
    end

    logic [7:0] sh_next;
    assign sh_next = {sh[6:0], sda_f};

    always_ff @(posedge clk) begin
        if (rst) begin
            state  <= IGN;
            kind   <= K_ADDR;
            bitcnt <= 3'd0;
            sda_o  <= 1'b1;
            rw     <= 1'b0;
            sh     <= 8'h00;
            tx     <= 8'h00;
        end else if (start_c) begin
            state  <= RX;
            kind   <= K_ADDR;
            bitcnt <= 3'd0;
            sda_o  <= 1'b1;
        end else if (stop_c) begin
            state  <= IGN;
            sda_o  <= 1'b1;
        end else begin
            case (state)
                IGN: begin
                end
                RX: begin
                    if (scl_rise) begin
                        sh <= sh_next;
                        if (bitcnt == 3'd7) begin
                            bitcnt <= 3'd0;
                            case (kind)
                                K_ADDR: begin
                                    if (sh_next[7:1] == 7'h3C) begin
                                        rw    <= sh_next[0];
                                        state <= ACKW;
                                    end else begin
                                        state <= IGN;
                                    end
                                end
                                K_PTR: begin
                                    ptr   <= sh_next;
                                    state <= ACKW;
                                end
                                default: begin
                                    case (ptr)
                                        8'd0: r0 <= sh_next;
                                        8'd1: r1 <= sh_next;
                                        8'd2: r2 <= sh_next;
                                        8'd3: r3 <= sh_next;
                                        default: begin end
                                    endcase
                                    ptr   <= ptr + 8'd1;
                                    state <= ACKW;
                                end
                            endcase
                        end else begin
                            bitcnt <= bitcnt + 3'd1;
                        end
                    end
                end
                ACKW: begin
                    if (scl_fall) begin
                        sda_o <= 1'b0;
                        state <= ACKD;
                    end
                end
                ACKD: begin
                    if (scl_fall) begin
                        bitcnt <= 3'd0;
                        if (kind == K_ADDR && rw) begin
                            tx    <= rdval;
                            sda_o <= rdval[7];
                            state <= TX;
                        end else begin
                            sda_o <= 1'b1;
                            state <= RX;
                            kind  <= (kind == K_ADDR) ? K_PTR : K_DATA;
                        end
                    end
                end
                TX: begin
                    if (scl_rise) begin
                        if (bitcnt == 3'd7) begin
                            ptr    <= ptr + 8'd1;
                            bitcnt <= 3'd0;
                            state  <= TXEND;
                        end else begin
                            bitcnt <= bitcnt + 3'd1;
                        end
                    end else if (scl_fall) begin
                        tx    <= {tx[6:0], 1'b0};
                        sda_o <= tx[6];
                    end
                end
                TXEND: begin
                    if (scl_fall) begin
                        sda_o <= 1'b1;
                        state <= MACK;
                    end
                end
                MACK: begin
                    if (scl_rise) begin
                        if (!sda_f) state <= MACKW;
                        else        state <= IGN;
                    end
                end
                MACKW: begin
                    if (scl_fall) begin
                        tx     <= rdval;
                        sda_o  <= rdval[7];
                        bitcnt <= 3'd0;
                        state  <= TX;
                    end
                end
                default: begin
                    state <= IGN;
                    sda_o <= 1'b1;
                end
            endcase
        end
    end

endmodule
