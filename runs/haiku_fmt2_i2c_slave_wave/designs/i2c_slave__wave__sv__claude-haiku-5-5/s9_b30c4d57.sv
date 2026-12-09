module i2c_glitch_filter (
    input  logic clk,
    input  logic rst,
    input  logic din,
    output logic dout
);
    logic       s1;
    logic       s2;
    logic [2:0] cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            s1   <= 1'b1;
            s2   <= 1'b1;
            dout <= 1'b1;
            cnt  <= 3'd0;
        end else begin
            s1 <= din;
            s2 <= s1;
            if (s2 != dout) begin
                if (cnt == 3'd4) begin
                    dout <= s2;
                    cnt  <= 3'd0;
                end else begin
                    cnt <= cnt + 3'd1;
                end
            end else begin
                cnt <= 3'd0;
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

    typedef enum logic [2:0] {
        S_IDLE,   // ignoring the bus until next START
        S_ADDR,   // receiving address byte
        S_AACK,   // device acknowledges address byte
        S_RX,     // receiving data byte
        S_RXACK,  // device acknowledges data byte
        S_TX      // sending data byte
    } state_t;

    state_t state;

    logic scl_f, sda_f;          // filtered bus lines
    logic scl_d, sda_d;          // delayed filtered lines
    logic scl_rise, scl_fall, start_ev, stop_ev;
    logic [3:0] bcnt;            // scl pulses since START / phase counter
    logic [7:0] shreg;           // receive shift register
    logic [7:0] txsh;            // transmit shift register
    logic [7:0] ptr;             // register pointer
    logic [7:0] rd_byte;         // register selected by pointer (read view)
    logic       first;           // next data byte is the pointer byte
    logic       rdir;            // direction of current transfer (1 = read)

    i2c_glitch_filter u_scl_filt (.clk(clk), .rst(rst), .din(scl),   .dout(scl_f));
    i2c_glitch_filter u_sda_filt (.clk(clk), .rst(rst), .din(sda_i), .dout(sda_f));

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_d <= 1'b1;
            sda_d <= 1'b1;
        end else begin
            scl_d <= scl_f;
            sda_d <= sda_f;
        end
    end

    always_comb begin
        scl_rise = scl_f & ~scl_d;
        scl_fall = ~scl_f & scl_d;
        start_ev = scl_f & sda_d & ~sda_f;
        stop_ev  = scl_f & ~sda_d & sda_f;
    end

    // Read view of the register map
    always_comb begin
        case (ptr)
            8'd0:    rd_byte = reg0_o;
            8'd1:    rd_byte = reg1_o;
            8'd2:    rd_byte = reg2_o;
            8'd3:    rd_byte = reg3_o;
            8'd4:    rd_byte = reg4_i;
            8'd5:    rd_byte = reg5_i;
            8'd6:    rd_byte = reg6_i;
            8'd7:    rd_byte = reg7_i;
            default: rd_byte = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state <= S_IDLE;
            bcnt  <= 4'd0;
            shreg <= 8'd0;
            txsh  <= 8'd0;
            ptr   <= 8'd0;
            first <= 1'b0;
            rdir  <= 1'b0;
            sda_o <= 1'b1;
            reg0_o <= 8'd0;
            reg1_o <= 8'd0;
            reg2_o <= 8'd0;
            reg3_o <= 8'd0;
        end else begin
            if (start_ev) begin
                state <= S_ADDR;
                bcnt  <= 4'd0;
            end else if (stop_ev) begin
                state <= S_IDLE;
            end else begin
                // ---------------- rising edge of scl: sample ----------------
                if (scl_rise) begin
                    bcnt <= bcnt + 4'd1;
                    case (state)
                        S_ADDR, S_RX: begin
                            if (bcnt < 4'd8) shreg <= {shreg[6:0], sda_f};
                        end
                        S_TX: begin
                            // 9th pulse: master acknowledge (low) or not (high)
                            if (bcnt == 4'd8 && sda_f) state <= S_IDLE;
                        end
                        default: ;
                    endcase
                end

                // ---------------- falling edge of scl: drive ----------------
                if (scl_fall) begin
                    case (state)
                        S_ADDR: begin
                            if (bcnt == 4'd8) begin
                                if (shreg[7:1] == 7'h3C) begin
                                    sda_o <= 1'b0;          // acknowledge address
                                    rdir  <= shreg[0];
                                    first <= 1'b1;
                                    state <= S_AACK;
                                end else begin
                                    state <= S_IDLE;        // not our address
                                end
                            end else begin
                                sda_o <= 1'b1;
                            end
                        end

                        S_AACK: begin
                            if (bcnt == 4'd9) begin
                                bcnt <= 4'd0;
                                if (rdir) begin
                                    state <= S_TX;
                                    sda_o <= rd_byte[7];
                                    txsh  <= {rd_byte[6:0], 1'b0};
                                    ptr   <= ptr + 8'd1;
                                end else begin
                                    state <= S_RX;
                                    sda_o <= 1'b1;
                                end
                            end
                        end

                        S_RX: begin
                            if (bcnt == 4'd8) begin
                                // full byte received: store it and acknowledge
                                if (first) begin
                                    ptr   <= shreg;
                                    first <= 1'b0;
                                end else begin
                                    case (ptr)
                                        8'd0: reg0_o <= shreg;
                                        8'd1: reg1_o <= shreg;
                                        8'd2: reg2_o <= shreg;
                                        8'd3: reg3_o <= shreg;
                                        default: ;
                                    endcase
                                    ptr <= ptr + 8'd1;
                                end
                                sda_o <= 1'b0;
                                state <= S_RXACK;
                            end else begin
                                sda_o <= 1'b1;
                            end
                        end

                        S_RXACK: begin
                            if (bcnt == 4'd9) begin
                                sda_o <= 1'b1;
                                bcnt  <= 4'd0;
                                state <= S_RX;
                            end
                        end

                        S_TX: begin
                            if (bcnt == 4'd8) begin
                                sda_o <= 1'b1;              // release for master ACK
                            end else if (bcnt == 4'd9) begin
                                bcnt  <= 4'd0;
                                sda_o <= rd_byte[7];
                                txsh  <= {rd_byte[6:0], 1'b0};
                                ptr   <= ptr + 8'd1;
                            end else begin
                                sda_o <= txsh[7];
                                txsh  <= {txsh[6:0], 1'b0};
                            end
                        end

                        default: begin
                            sda_o <= 1'b1;
                        end
                    endcase
                end
            end
        end
    end

endmodule
