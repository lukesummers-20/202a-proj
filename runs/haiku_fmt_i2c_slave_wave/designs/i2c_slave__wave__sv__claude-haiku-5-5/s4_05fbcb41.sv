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
        S_IDLE,
        S_ADDR,
        S_ADDR_ACK,
        S_RX,
        S_RX_ACK,
        S_TX,
        S_TX_ACK
    } state_t;

    state_t state;

    // Input synchronizers and glitch filters
    logic scl_s1, scl_s2, sda_s1, sda_s2;
    logic scl_f, sda_f;
    logic scl_prev, sda_prev;
    logic [2:0] scl_cnt, sda_cnt;

    // Event signals
    logic scl_rise, scl_fall, sda_fall, sda_rise, start_ev, stop_ev;

    // Protocol state
    logic [3:0] bitcnt;
    logic [7:0] sh;
    logic [7:0] ptr;
    logic       rw;
    logic       first;
    logic       nack;
    logic [7:0] rd_val;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s1  <= 1'b1;
            scl_s2  <= 1'b1;
            sda_s1  <= 1'b1;
            sda_s2  <= 1'b1;
            scl_f   <= 1'b1;
            sda_f   <= 1'b1;
            scl_cnt <= 3'd0;
            sda_cnt <= 3'd0;
        end else begin
            scl_s1 <= scl;
            scl_s2 <= scl_s1;
            sda_s1 <= sda_i;
            sda_s2 <= sda_s1;

            // scl filter: a level must persist for 5 samples to be accepted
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

            // sda filter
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

    always_ff @(posedge clk) begin
        scl_prev <= scl_f;
        sda_prev <= sda_f;
    end

    always_comb begin
        scl_rise = scl_f & ~scl_prev;
        scl_fall = ~scl_f & scl_prev;
        sda_fall = ~sda_f & sda_prev;
        sda_rise = sda_f & ~sda_prev;
        start_ev = sda_fall & scl_f;
        stop_ev  = sda_rise & scl_f;
    end

    // Read data multiplexer
    always_comb begin
        case (ptr)
            8'd0:    rd_val = reg0_o;
            8'd1:    rd_val = reg1_o;
            8'd2:    rd_val = reg2_o;
            8'd3:    rd_val = reg3_o;
            8'd4:    rd_val = reg4_i;
            8'd5:    rd_val = reg5_i;
            8'd6:    rd_val = reg6_i;
            8'd7:    rd_val = reg7_i;
            default: rd_val = 8'h00;
        endcase
    end

    // Protocol state machine
    always_ff @(posedge clk) begin
        if (rst) begin
            state  <= S_IDLE;
            bitcnt <= 4'd0;
            sh     <= 8'd0;
            ptr    <= 8'd0;
            rw     <= 1'b0;
            first  <= 1'b0;
            nack   <= 1'b0;
            sda_o  <= 1'b1;
            reg0_o <= 8'd0;
            reg1_o <= 8'd0;
            reg2_o <= 8'd0;
            reg3_o <= 8'd0;
        end else if (start_ev) begin
            state  <= S_ADDR;
            bitcnt <= 4'd0;
            sda_o  <= 1'b1;
        end else if (stop_ev) begin
            state  <= S_IDLE;
            bitcnt <= 4'd0;
            sda_o  <= 1'b1;
        end else if (scl_rise) begin
            case (state)
                S_ADDR, S_RX: begin
                    sh     <= {sh[6:0], sda_f};
                    bitcnt <= bitcnt + 4'd1;
                end
                S_TX_ACK: begin
                    nack <= sda_f;
                end
                default: ;
            endcase
        end else if (scl_fall) begin
            case (state)
                S_ADDR: begin
                    if (bitcnt == 4'd8) begin
                        bitcnt <= 4'd0;
                        if (sh[7:1] == 7'h3C) begin
                            sda_o <= 1'b0;
                            rw    <= sh[0];
                            if (!sh[0]) first <= 1'b1;
                            state <= S_ADDR_ACK;
                        end else begin
                            sda_o <= 1'b1;
                            state <= S_IDLE;
                        end
                    end
                end

                S_ADDR_ACK: begin
                    if (rw) begin
                        sda_o  <= rd_val[7];
                        sh     <= {rd_val[6:0], 1'b0};
                        bitcnt <= 4'd1;
                        state  <= S_TX;
                    end else begin
                        sda_o  <= 1'b1;
                        bitcnt <= 4'd0;
                        state  <= S_RX;
                    end
                end

                S_RX: begin
                    if (bitcnt == 4'd8) begin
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
                        sda_o  <= 1'b0;
                        bitcnt <= 4'd0;
                        state  <= S_RX_ACK;
                    end
                end

                S_RX_ACK: begin
                    sda_o <= 1'b1;
                    state <= S_RX;
                end

                S_TX: begin
                    if (bitcnt < 4'd8) begin
                        sda_o  <= sh[7];
                        sh     <= {sh[6:0], 1'b0};
                        bitcnt <= bitcnt + 4'd1;
                    end else begin
                        sda_o  <= 1'b1;
                        bitcnt <= 4'd0;
                        ptr    <= ptr + 8'd1;
                        state  <= S_TX_ACK;
                    end
                end

                S_TX_ACK: begin
                    if (nack) begin
                        sda_o <= 1'b1;
                        state <= S_IDLE;
                    end else begin
                        sda_o  <= rd_val[7];
                        sh     <= {rd_val[6:0], 1'b0};
                        bitcnt <= 4'd1;
                        state  <= S_TX;
                    end
                end

                default: ;
            endcase
        end
    end

endmodule
