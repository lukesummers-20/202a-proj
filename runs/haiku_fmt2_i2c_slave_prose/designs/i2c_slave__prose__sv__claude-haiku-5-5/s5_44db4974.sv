module i2c_input_filter (
    input  logic clk,
    input  logic rst,
    input  logic d,     // raw asynchronous input
    output logic q      // synchronized, glitch-filtered output
);
    logic       s1;
    logic       s2;
    logic [2:0] cnt;

    // A change is accepted only after 5 consecutive differing samples,
    // so pulses of 4 clk cycles or fewer are ignored.
    always_ff @(posedge clk) begin
        if (rst) begin
            s1  <= 1'b1;
            s2  <= 1'b1;
            cnt <= 3'd0;
            q   <= 1'b1;
        end else begin
            s1 <= d;
            s2 <= s1;
            if (s2 == q) begin
                cnt <= 3'd0;
            end else if (cnt == 3'd4) begin
                q   <= s2;
                cnt <= 3'd0;
            end else begin
                cnt <= cnt + 3'd1;
            end
        end
    end
endmodule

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
        ST_IDLE,
        ST_ADDR,
        ST_AACK_SET,
        ST_AACK_HOLD,
        ST_AACK_REL,
        ST_RX,
        ST_RXACK_SET,
        ST_RXACK_HOLD,
        ST_RXACK_REL,
        ST_TXSET,
        ST_TXHOLD,
        ST_TXREL,
        ST_TXACK
    } state_t;

    state_t     state;
    logic       scl_f, sda_f;
    logic       scl_p, sda_p;
    logic       scl_rise, scl_fall, sda_fall, sda_rise;
    logic       start_ev, stop_ev;
    logic [3:0] bitcnt;
    logic [7:0] shreg;
    logic [7:0] txsh;
    logic [7:0] ptr;
    logic       rw_q;
    logic       match_q;
    logic       ptr_phase;
    logic [7:0] rx_byte;
    logic [7:0] rd_byte;

    logic [7:0] reg0_q, reg1_q, reg2_q, reg3_q;

    i2c_input_filter u_scl_filter (
        .clk(clk), .rst(rst), .d(scl), .q(scl_f)
    );

    i2c_input_filter u_sda_filter (
        .clk(clk), .rst(rst), .d(sda_i), .q(sda_f)
    );

    // Edge detection on filtered signals
    always_ff @(posedge clk) begin
        if (rst) begin
            scl_p <= 1'b1;
            sda_p <= 1'b1;
        end else begin
            scl_p <= scl_f;
            sda_p <= sda_f;
        end
    end

    always_comb begin
        scl_rise = scl_f && !scl_p;
        scl_fall = !scl_f && scl_p;
        sda_fall = !sda_f && sda_p;
        sda_rise = sda_f && !sda_p;
        start_ev = sda_fall && scl_f;
        stop_ev  = sda_rise && scl_f;
    end

    always_comb begin
        rx_byte = {shreg[6:0], sda_f};
    end

    always_comb begin
        case (ptr[2:0])
            3'd0: rd_byte = reg0_q;
            3'd1: rd_byte = reg1_q;
            3'd2: rd_byte = reg2_q;
            3'd3: rd_byte = reg3_q;
            3'd4: rd_byte = reg4_i;
            3'd5: rd_byte = reg5_i;
            3'd6: rd_byte = reg6_i;
            3'd7: rd_byte = reg7_i;
            default: rd_byte = 8'h00;
        endcase
        if (ptr > 8'd7) rd_byte = 8'h00;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state     <= ST_IDLE;
            sda_o     <= 1'b1;
            reg0_q    <= 8'h00;
            reg1_q    <= 8'h00;
            reg2_q    <= 8'h00;
            reg3_q    <= 8'h00;
            ptr       <= 8'h00;
            bitcnt    <= 4'd0;
            shreg     <= 8'h00;
            txsh      <= 8'h00;
            rw_q      <= 1'b0;
            match_q   <= 1'b0;
            ptr_phase <= 1'b0;
        end else if (start_ev) begin
            state  <= ST_ADDR;
            bitcnt <= 4'd0;
            sda_o  <= 1'b1;
        end else if (stop_ev) begin
            state <= ST_IDLE;
            sda_o <= 1'b1;
        end else begin
            case (state)
                ST_IDLE: begin
                    sda_o <= 1'b1;
                end

                // Receive the address byte
                ST_ADDR: begin
                    if (scl_rise) begin
                        shreg <= {shreg[6:0], sda_f};
                        if (bitcnt == 4'd7) begin
                            match_q <= (shreg[6:0] == 7'h3C);
                            rw_q    <= sda_f;
                            bitcnt  <= 4'd0;
                            state   <= ST_AACK_SET;
                        end else begin
                            bitcnt <= bitcnt + 4'd1;
                        end
                    end
                end

                // Drive acknowledge of the address byte
                ST_AACK_SET: begin
                    if (scl_fall) begin
                        if (match_q) begin
                            sda_o <= 1'b0;
                            state <= ST_AACK_HOLD;
                        end else begin
                            sda_o <= 1'b1;
                            state <= ST_IDLE;
                        end
                    end
                end

                ST_AACK_HOLD: begin
                    if (scl_rise) state <= ST_AACK_REL;
                end

                // Release the line and start the data phase
                ST_AACK_REL: begin
                    if (scl_fall) begin
                        if (rw_q) begin
                            // Read: send MSB of selected register now
                            sda_o     <= rd_byte[7];
                            txsh      <= {rd_byte[6:0], 1'b0};
                            ptr       <= ptr + 8'd1;
                            bitcnt    <= 4'd1;
                            state     <= ST_TXHOLD;
                        end else begin
                            sda_o     <= 1'b1;
                            bitcnt    <= 4'd0;
                            ptr_phase <= 1'b1;
                            state     <= ST_RX;
                        end
                    end
                end

                // Receive a write-transfer data byte
                ST_RX: begin
                    if (scl_rise) begin
                        shreg <= {shreg[6:0], sda_f};
                        if (bitcnt == 4'd7) begin
                            bitcnt <= 4'd0;
                            state  <= ST_RXACK_SET;
                            if (ptr_phase) begin
                                ptr <= rx_byte;
                            end else begin
                                ptr <= ptr + 8'd1;
                                case (ptr[1:0])
                                    2'd0: if (ptr < 8'd4) reg0_q <= rx_byte;
                                    2'd1: if (ptr < 8'd4) reg1_q <= rx_byte;
                                    2'd2: if (ptr < 8'd4) reg2_q <= rx_byte;
                                    2'd3: if (ptr < 8'd4) reg3_q <= rx_byte;
                                    default: ;
                                endcase
                            end
                            ptr_phase <= 1'b0;
                        end else begin
                            bitcnt <= bitcnt + 4'd1;
                        end
                    end
                end

                ST_RXACK_SET: begin
                    if (scl_fall) begin
                        sda_o <= 1'b0;
                        state <= ST_RXACK_HOLD;
                    end
                end

                ST_RXACK_HOLD: begin
                    if (scl_rise) state <= ST_RXACK_REL;
                end

                ST_RXACK_REL: begin
                    if (scl_fall) begin
                        sda_o <= 1'b1;
                        state <= ST_RX;
                    end
                end

                // Transmit a read-transfer data byte
                ST_TXSET: begin
                    if (scl_fall) begin
                        sda_o  <= txsh[7];
                        txsh   <= {txsh[6:0], 1'b1};
                        bitcnt <= bitcnt + 4'd1;
                        state  <= ST_TXHOLD;
                    end
                end

                ST_TXHOLD: begin
                    if (scl_rise) begin
                        if (bitcnt == 4'd8) state <= ST_TXREL;
                        else                state <= ST_TXSET;
                    end
                end

                ST_TXREL: begin
                    if (scl_fall) begin
                        sda_o <= 1'b1;
                        state <= ST_TXACK;
                    end
                end

                // Sample master's acknowledge
                ST_TXACK: begin
                    if (scl_rise) begin
                        if (sda_f == 1'b0) begin
                            txsh   <= rd_byte;
                            ptr    <= ptr + 8'd1;
                            bitcnt <= 4'd0;
                            state  <= ST_TXSET;
                        end else begin
                            state <= ST_IDLE;
                        end
                    end
                end

                default: begin
                    state <= ST_IDLE;
                    sda_o <= 1'b1;
                end
            endcase
        end
    end

    assign reg0_o = reg0_q;
    assign reg1_o = reg1_q;
    assign reg2_o = reg2_q;
    assign reg3_o = reg3_q;

endmodule
