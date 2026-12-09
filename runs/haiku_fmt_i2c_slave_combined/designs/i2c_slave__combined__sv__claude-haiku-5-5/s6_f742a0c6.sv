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
    // Input synchronisation and glitch filter (pulses <= 4 clk are removed)
    // ------------------------------------------------------------------
    logic scl_r1, scl_r2, scl_f, scl_p;
    logic sda_r1, sda_r2, sda_f, sda_p;
    logic [4:0] scl_h, sda_h;

    always_ff @(posedge clk) begin
        scl_r1 <= scl;
        scl_r2 <= scl_r1;
        scl_h  <= {scl_h[3:0], scl_r2};
        if (scl_h == 5'h1F)      scl_f <= 1'b1;
        else if (scl_h == 5'h00) scl_f <= 1'b0;
        scl_p  <= scl_f;

        sda_r1 <= sda_i;
        sda_r2 <= sda_r1;
        sda_h  <= {sda_h[3:0], sda_r2};
        if (sda_h == 5'h1F)      sda_f <= 1'b1;
        else if (sda_h == 5'h00) sda_f <= 1'b0;
        sda_p  <= sda_f;
    end

    // ------------------------------------------------------------------
    // Edge events
    // ------------------------------------------------------------------
    logic sclr, sclf, start_ev, stop_ev;
    always_comb begin
        sclr     = scl_f & ~scl_p;
        sclf     = ~scl_f & scl_p;
        start_ev = scl_f & sda_p & ~sda_f;
        stop_ev  = scl_f & ~sda_p & sda_f;
    end

    // ------------------------------------------------------------------
    // Protocol state machine
    // ------------------------------------------------------------------
    typedef enum logic [3:0] {
        ST_IGN,    // not addressed / idle: ignore bus until START
        ST_ADDR,   // receiving address byte
        ST_AACK1,  // drive address acknowledge
        ST_AACK2,  // release address acknowledge
        ST_RX,     // receiving data byte (write transfer)
        ST_RACK1,  // drive acknowledge of received byte
        ST_RACK2,  // release acknowledge of received byte
        ST_TX,     // transmitting data byte (read transfer)
        ST_TACK    // receiving master acknowledge
    } state_t;

    state_t      state;
    logic [3:0]  cnt;
    logic [7:0]  sh;
    logic [7:0]  cur;
    logic [7:0]  tx_sh;
    logic [7:0]  ptr;
    logic        is_rd;
    logic        first;
    logic        ack_in;

    logic [7:0] rd_val;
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

    always_ff @(posedge clk) begin
        if (rst) begin
            state  <= ST_IGN;
            sda_o  <= 1'b1;
            ptr    <= 8'd0;
            reg0_o <= 8'd0;
            reg1_o <= 8'd0;
            reg2_o <= 8'd0;
            reg3_o <= 8'd0;
            cnt    <= 4'd0;
            sh     <= 8'd0;
            cur    <= 8'd0;
            tx_sh  <= 8'd0;
            is_rd  <= 1'b0;
            first  <= 1'b0;
            ack_in <= 1'b0;
        end else if (start_ev) begin
            state <= ST_ADDR;
            cnt   <= 4'd0;
            sh    <= 8'd0;
        end else if (stop_ev) begin
            state <= ST_IGN;
            sda_o <= 1'b1;
        end else begin
            case (state)
                ST_IGN: begin
                    sda_o <= 1'b1;
                end

                ST_ADDR: begin
                    if (sclr) begin
                        sh  <= {sh[6:0], sda_f};
                        cnt <= cnt + 4'd1;
                        if (cnt == 4'd7) begin
                            cur   <= {sh[6:0], sda_f};
                            state <= ST_AACK1;
                        end
                    end
                end

                ST_AACK1: begin
                    if (sclf) begin
                        if (cur[7:1] == 7'h3C) begin
                            sda_o  <= 1'b0;
                            is_rd  <= cur[0];
                            state  <= ST_AACK2;
                        end else begin
                            sda_o  <= 1'b1;
                            state  <= ST_IGN;
                        end
                    end
                end

                ST_AACK2: begin
                    if (sclf) begin
                        if (is_rd) begin
                            sda_o <= rd_val[7];
                            tx_sh <= {rd_val[6:0], 1'b0};
                            ptr   <= ptr + 8'd1;
                            cnt   <= 4'd0;
                            state <= ST_TX;
                        end else begin
                            sda_o <= 1'b1;
                            first <= 1'b1;
                            cnt   <= 4'd0;
                            sh    <= 8'd0;
                            state <= ST_RX;
                        end
                    end
                end

                ST_RX: begin
                    if (sclr) begin
                        sh  <= {sh[6:0], sda_f};
                        cnt <= cnt + 4'd1;
                        if (cnt == 4'd7) begin
                            cur   <= {sh[6:0], sda_f};
                            state <= ST_RACK1;
                        end
                    end
                end

                ST_RACK1: begin
                    if (sclf) begin
                        sda_o <= 1'b0;
                        if (first) begin
                            ptr <= cur;
                        end else begin
                            case (ptr)
                                8'd0:    reg0_o <= cur;
                                8'd1:    reg1_o <= cur;
                                8'd2:    reg2_o <= cur;
                                8'd3:    reg3_o <= cur;
                                default: ;
                            endcase
                            ptr <= ptr + 8'd1;
                        end
                        first <= 1'b0;
                        state <= ST_RACK2;
                    end
                end

                ST_RACK2: begin
                    if (sclf) begin
                        sda_o <= 1'b1;
                        cnt   <= 4'd0;
                        sh    <= 8'd0;
                        state <= ST_RX;
                    end
                end

                ST_TX: begin
                    if (sclr) begin
                        cnt <= cnt + 4'd1;
                    end else if (sclf) begin
                        if (cnt == 4'd8) begin
                            sda_o <= 1'b1;
                            state <= ST_TACK;
                        end else begin
                            sda_o <= tx_sh[7];
                            tx_sh <= {tx_sh[6:0], 1'b0};
                        end
                    end
                end

                ST_TACK: begin
                    if (sclr) begin
                        ack_in <= ~sda_f;
                    end else if (sclf) begin
                        if (ack_in) begin
                            sda_o <= rd_val[7];
                            tx_sh <= {rd_val[6:0], 1'b0};
                            ptr   <= ptr + 8'd1;
                            cnt   <= 4'd0;
                            state <= ST_TX;
                        end else begin
                            sda_o <= 1'b1;
                            state <= ST_IGN;
                        end
                    end
                end

                default: begin
                    state <= ST_IGN;
                    sda_o <= 1'b1;
                end
            endcase
        end
    end

endmodule
