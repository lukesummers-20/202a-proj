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
        S_RX,
        S_ACKD,
        S_ACKW,
        S_ACKR,
        S_TX,
        S_TXACKP,
        S_TXACKS
    } state_t;

    state_t state;

    // Input synchronizers and glitch filters
    logic s1_scl, s2_scl, s1_sda, s2_sda;
    logic scl_f, sda_f, scl_pf, sda_pf;
    logic [2:0] scl_cnt, sda_cnt;

    // Events (one-cycle pulses)
    logic ev_start, ev_stop, ev_sclr, ev_sclf;

    // Datapath
    logic [2:0] bitcnt;
    logic [7:0] shreg;
    logic [7:0] ptr;
    logic       is_read;
    logic       first;
    logic       ackflag;
    logic [7:0] rx_next;
    logic [7:0] rd_val;
    logic [7:0] rf [0:3];

    assign reg0_o = rf[0];
    assign reg1_o = rf[1];
    assign reg2_o = rf[2];
    assign reg3_o = rf[3];

    assign rx_next = {shreg[6:0], sda_f};

    always_comb begin
        case (ptr)
            8'd0:    rd_val = rf[0];
            8'd1:    rd_val = rf[1];
            8'd2:    rd_val = rf[2];
            8'd3:    rd_val = rf[3];
            8'd4:    rd_val = reg4_i;
            8'd5:    rd_val = reg5_i;
            8'd6:    rd_val = reg6_i;
            8'd7:    rd_val = reg7_i;
            default: rd_val = 8'h00;
        endcase
    end

    assign ev_start = sda_pf & ~sda_f & scl_f;
    assign ev_stop  = ~sda_pf & sda_f & scl_f;
    assign ev_sclr  = ~scl_pf & scl_f;
    assign ev_sclf  = scl_pf & ~scl_f;

    // Synchronizers and glitch filters: a level change is accepted only after
    // five consecutive samples at the new level.
    always_ff @(posedge clk) begin
        if (rst) begin
            s1_scl  <= 1'b1;
            s2_scl  <= 1'b1;
            s1_sda  <= 1'b1;
            s2_sda  <= 1'b1;
            scl_f   <= 1'b1;
            sda_f   <= 1'b1;
            scl_pf  <= 1'b1;
            sda_pf  <= 1'b1;
            scl_cnt <= 3'd0;
            sda_cnt <= 3'd0;
        end else begin
            s1_scl <= scl;
            s2_scl <= s1_scl;
            s1_sda <= sda_i;
            s2_sda <= s1_sda;
            scl_pf <= scl_f;
            sda_pf <= sda_f;

            if (s2_scl == scl_f) begin
                scl_cnt <= 3'd0;
            end else if (scl_cnt == 3'd4) begin
                scl_f   <= s2_scl;
                scl_cnt <= 3'd0;
            end else begin
                scl_cnt <= scl_cnt + 3'd1;
            end

            if (s2_sda == sda_f) begin
                sda_cnt <= 3'd0;
            end else if (sda_cnt == 3'd4) begin
                sda_f   <= s2_sda;
                sda_cnt <= 3'd0;
            end else begin
                sda_cnt <= sda_cnt + 3'd1;
            end
        end
    end

    // Protocol state machine
    always_ff @(posedge clk) begin
        if (rst) begin
            state   <= S_IDLE;
            sda_o   <= 1'b1;
            ptr     <= 8'd0;
            rf[0]   <= 8'd0;
            rf[1]   <= 8'd0;
            rf[2]   <= 8'd0;
            rf[3]   <= 8'd0;
            bitcnt  <= 3'd0;
            shreg   <= 8'd0;
            is_read <= 1'b0;
            first   <= 1'b0;
            ackflag <= 1'b0;
        end else if (ev_start) begin
            state  <= S_ADDR;
            bitcnt <= 3'd0;
            sda_o  <= 1'b1;
        end else if (ev_stop) begin
            state  <= S_IDLE;
            sda_o  <= 1'b1;
        end else begin
            case (state)
                S_IDLE: begin
                    // ignore everything until the next START
                end

                S_ADDR: begin
                    if (ev_sclr) begin
                        shreg <= rx_next;
                        if (bitcnt == 3'd7) begin
                            bitcnt  <= 3'd0;
                            state   <= S_ACKD;
                            ackflag <= (rx_next[7:1] == 7'h3C);
                            is_read <= rx_next[0];
                            first   <= 1'b1;
                        end else begin
                            bitcnt <= bitcnt + 3'd1;
                        end
                    end
                end

                S_RX: begin
                    if (ev_sclr) begin
                        shreg <= rx_next;
                        if (bitcnt == 3'd7) begin
                            bitcnt  <= 3'd0;
                            state   <= S_ACKD;
                            ackflag <= 1'b1;
                            if (first) begin
                                ptr   <= rx_next;
                                first <= 1'b0;
                            end else begin
                                ptr <= ptr + 8'd1;
                                if (ptr < 8'd4) rf[ptr[1:0]] <= rx_next;
                            end
                        end else begin
                            bitcnt <= bitcnt + 3'd1;
                        end
                    end
                end

                S_ACKD: begin
                    if (ev_sclf) begin
                        sda_o <= ~ackflag;
                        state <= S_ACKW;
                    end
                end

                S_ACKW: begin
                    if (ev_sclr) state <= S_ACKR;
                end

                S_ACKR: begin
                    if (ev_sclf) begin
                        if (ackflag && is_read) begin
                            sda_o  <= rd_val[7];
                            shreg  <= rd_val;
                            ptr    <= ptr + 8'd1;
                            bitcnt <= 3'd0;
                            state  <= S_TX;
                        end else if (ackflag) begin
                            sda_o  <= 1'b1;
                            bitcnt <= 3'd0;
                            state  <= S_RX;
                        end else begin
                            sda_o  <= 1'b1;
                            state  <= S_IDLE;
                        end
                    end
                end

                S_TX: begin
                    if (ev_sclf) begin
                        sda_o <= shreg[7];
                    end else if (ev_sclr) begin
                        shreg <= {shreg[6:0], 1'b0};
                        if (bitcnt == 3'd7) begin
                            bitcnt <= 3'd0;
                            state  <= S_TXACKP;
                        end else begin
                            bitcnt <= bitcnt + 3'd1;
                        end
                    end
                end

                S_TXACKP: begin
                    if (ev_sclf) begin
                        sda_o <= 1'b1;
                        state <= S_TXACKS;
                    end
                end

                S_TXACKS: begin
                    if (ev_sclr) begin
                        if (sda_f == 1'b0) begin
                            shreg  <= rd_val;
                            ptr    <= ptr + 8'd1;
                            bitcnt <= 3'd0;
                            state  <= S_TX;
                        end else begin
                            state  <= S_IDLE;
                        end
                    end
                end

                default: state <= S_IDLE;
            endcase
        end
    end

endmodule
