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

    typedef enum logic [2:0] {S_IGN, S_RX, S_ACKP, S_TX, S_MACK} state_t;

    state_t state;

    // Glitch filter / synchronizer
    logic [4:0] scl_hist, sda_hist;
    logic       scl_f, sda_f, scl_fp, sda_fp;

    // Edge / condition events
    logic scl_rise, scl_fall, start_ev, stop_ev;

    logic [2:0] bitcnt;
    logic [7:0] shr, txshr, ptr, rdv, full;
    logic       in_addr, first, read_ack;

    // Filtered inputs: a level change is accepted only after 5 identical samples
    always_ff @(posedge clk) begin
        if (rst) begin
            scl_hist <= 5'h1f;
            sda_hist <= 5'h1f;
            scl_f    <= 1'b1;
            sda_f    <= 1'b1;
            scl_fp   <= 1'b1;
            sda_fp   <= 1'b1;
        end else begin
            scl_hist <= {scl_hist[3:0], scl};
            sda_hist <= {sda_hist[3:0], sda_i};
            if (scl_hist == 5'h1f)      scl_f <= 1'b1;
            else if (scl_hist == 5'h00) scl_f <= 1'b0;
            if (sda_hist == 5'h1f)      sda_f <= 1'b1;
            else if (sda_hist == 5'h00) sda_f <= 1'b0;
            scl_fp <= scl_f;
            sda_fp <= sda_f;
        end
    end

    always_comb begin
        scl_rise = scl_f & ~scl_fp;
        scl_fall = ~scl_f & scl_fp;
        start_ev = ~sda_f & sda_fp & scl_f;
        stop_ev  = sda_f & ~sda_fp & scl_f;
        full     = {shr[6:0], sda_f};
        if (ptr[7:3] != 5'd0) begin
            rdv = 8'h00;
        end else begin
            case (ptr[2:0])
                3'd0: rdv = reg0_o;
                3'd1: rdv = reg1_o;
                3'd2: rdv = reg2_o;
                3'd3: rdv = reg3_o;
                3'd4: rdv = reg4_i;
                3'd5: rdv = reg5_i;
                3'd6: rdv = reg6_i;
                default: rdv = reg7_i;
            endcase
        end
    end

    // Protocol state machine
    always_ff @(posedge clk) begin
        if (rst) begin
            state   <= S_IGN;
            sda_o   <= 1'b1;
            bitcnt  <= 3'd0;
            shr     <= 8'h00;
            txshr   <= 8'h00;
            ptr     <= 8'h00;
            in_addr <= 1'b0;
            first   <= 1'b0;
            read_ack <= 1'b0;
            reg0_o  <= 8'h00;
            reg1_o  <= 8'h00;
            reg2_o  <= 8'h00;
            reg3_o  <= 8'h00;
        end else if (start_ev) begin
            state   <= S_RX;
            in_addr <= 1'b1;
            bitcnt  <= 3'd0;
            sda_o   <= 1'b1;
        end else if (stop_ev) begin
            state <= S_IGN;
            sda_o <= 1'b1;
        end else begin
            case (state)
                S_IGN: begin
                    sda_o <= 1'b1;
                end

                S_RX: begin
                    if (scl_fall) sda_o <= 1'b1;
                    if (scl_rise) begin
                        shr    <= full;
                        bitcnt <= bitcnt + 3'd1;
                        if (bitcnt == 3'd7) begin
                            bitcnt <= 3'd0;
                            if (in_addr) begin
                                in_addr <= 1'b0;
                                if (full[7:1] == 7'h3C) begin
                                    read_ack <= full[0];
                                    first    <= ~full[0];
                                    state    <= S_ACKP;
                                end else begin
                                    state <= S_IGN;
                                end
                            end else begin
                                read_ack <= 1'b0;
                                if (first) begin
                                    ptr   <= full;
                                    first <= 1'b0;
                                end else begin
                                    ptr <= ptr + 8'd1;
                                    if (ptr == 8'd0) reg0_o <= full;
                                    if (ptr == 8'd1) reg1_o <= full;
                                    if (ptr == 8'd2) reg2_o <= full;
                                    if (ptr == 8'd3) reg3_o <= full;
                                end
                                state <= S_ACKP;
                            end
                        end
                    end
                end

                S_ACKP: begin
                    if (scl_fall) sda_o <= 1'b0;
                    if (scl_rise) begin
                        bitcnt <= 3'd0;
                        if (read_ack) begin
                            state <= S_TX;
                            txshr <= rdv;
                        end else begin
                            state <= S_RX;
                        end
                    end
                end

                S_TX: begin
                    if (scl_fall) begin
                        sda_o <= txshr[7];
                        txshr <= {txshr[6:0], 1'b0};
                    end
                    if (scl_rise) begin
                        bitcnt <= bitcnt + 3'd1;
                        if (bitcnt == 3'd7) begin
                            bitcnt <= 3'd0;
                            state  <= S_MACK;
                            ptr    <= ptr + 8'd1;
                        end
                    end
                end

                S_MACK: begin
                    if (scl_fall) sda_o <= 1'b1;
                    if (scl_rise) begin
                        if (~sda_f) begin
                            state  <= S_TX;
                            txshr  <= rdv;
                            bitcnt <= 3'd0;
                        end else begin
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

endmodule
