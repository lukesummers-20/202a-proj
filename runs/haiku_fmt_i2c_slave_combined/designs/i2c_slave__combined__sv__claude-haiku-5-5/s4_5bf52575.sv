module i2c_glitch_filter (
    input  logic clk,
    input  logic rst,
    input  logic d,
    output logic q
);
    logic       s1;
    logic       s2;
    logic [2:0] cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            s1  <= 1'b1;
            s2  <= 1'b1;
            q   <= 1'b1;
            cnt <= 3'd0;
        end else begin
            s1 <= d;
            s2 <= s1;
            if (s2 != q) begin
                if (cnt == 3'd4) begin
                    q   <= s2;
                    cnt <= 3'd0;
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
        S_IDLE,   // waiting for START
        S_RX,     // receiving a byte (address or data)
        S_ACK,    // device drives acknowledge bit
        S_TX,     // device sends a data bit
        S_RACK,   // master acknowledge bit of a read byte
        S_IGN     // address not ours: ignore until next START
    } state_t;

    state_t state;

    logic scl_f, sda_f;
    logic scl_p, sda_p;
    logic scl_rise, scl_fall, start_ev, stop_ev;

    logic [7:0] sh;      // receive shift register
    logic [7:0] txsh;    // transmit shift register
    logic [3:0] cnt;     // bit counter
    logic [7:0] pointer; // register pointer
    logic       is_addr; // current RX byte is the address byte
    logic       first;   // next RX data byte is the pointer byte
    logic       rd;      // transfer direction (1 = read)
    logic       ackm;    // master acknowledge sampled for read byte

    logic [7:0] rdval;

    i2c_glitch_filter u_scl_f (.clk(clk), .rst(rst), .d(scl), .q(scl_f));
    i2c_glitch_filter u_sda_f (.clk(clk), .rst(rst), .d(sda_i), .q(sda_f));

    always_comb begin
        scl_rise = scl_f & ~scl_p;
        scl_fall = ~scl_f & scl_p;
        start_ev = sda_p & ~sda_f & scl_f;
        stop_ev  = ~sda_p & sda_f & scl_f;
    end

    always_comb begin
        case (pointer)
            8'd0:    rdval = reg0_o;
            8'd1:    rdval = reg1_o;
            8'd2:    rdval = reg2_o;
            8'd3:    rdval = reg3_o;
            8'd4:    rdval = reg4_i;
            8'd5:    rdval = reg5_i;
            8'd6:    rdval = reg6_i;
            8'd7:    rdval = reg7_i;
            default: rdval = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state    <= S_IDLE;
            sda_o    <= 1'b1;
            reg0_o   <= 8'h00;
            reg1_o   <= 8'h00;
            reg2_o   <= 8'h00;
            reg3_o   <= 8'h00;
            pointer  <= 8'h00;
            sh       <= 8'h00;
            txsh     <= 8'h00;
            cnt      <= 4'd0;
            is_addr  <= 1'b0;
            first    <= 1'b0;
            rd       <= 1'b0;
            ackm     <= 1'b0;
            scl_p    <= 1'b1;
            sda_p    <= 1'b1;
        end else begin
            scl_p <= scl_f;
            sda_p <= sda_f;

            if (start_ev) begin
                state   <= S_RX;
                is_addr <= 1'b1;
                cnt     <= 4'd0;
                sda_o   <= 1'b1;
            end else if (stop_ev) begin
                state <= S_IDLE;
                sda_o <= 1'b1;
            end else begin
                case (state)
                    S_IDLE, S_IGN: begin
                        sda_o <= 1'b1;
                    end

                    S_RX: begin
                        if (scl_rise) begin
                            sh  <= {sh[6:0], sda_f};
                            cnt <= cnt + 4'd1;
                        end else if (scl_fall && cnt == 4'd8) begin
                            cnt <= 4'd0;
                            if (is_addr) begin
                                is_addr <= 1'b0;
                                if (sh[7:1] == 7'h3C) begin
                                    rd    <= sh[0];
                                    first <= 1'b1;
                                    sda_o <= 1'b0;
                                    state <= S_ACK;
                                end else begin
                                    sda_o <= 1'b1;
                                    state <= S_IGN;
                                end
                            end else begin
                                sda_o <= 1'b0;
                                state <= S_ACK;
                                if (first) begin
                                    pointer <= sh;
                                    first   <= 1'b0;
                                end else begin
                                    pointer <= pointer + 8'd1;
                                    if (pointer == 8'd0) reg0_o <= sh;
                                    else if (pointer == 8'd1) reg1_o <= sh;
                                    else if (pointer == 8'd2) reg2_o <= sh;
                                    else if (pointer == 8'd3) reg3_o <= sh;
                                end
                            end
                        end
                    end

                    S_ACK: begin
                        if (scl_fall) begin
                            cnt   <= 4'd0;
                            sda_o <= 1'b1;
                            if (rd) begin
                                // read transfer: load first byte and drive its MSB
                                sda_o <= rdval[7];
                                txsh  <= {rdval[6:0], 1'b0};
                                pointer <= pointer + 8'd1;
                                cnt   <= 4'd1;
                                state <= S_TX;
                            end else begin
                                state <= S_RX;
                            end
                        end
                    end

                    S_TX: begin
                        if (scl_fall) begin
                            if (cnt == 4'd8) begin
                                sda_o <= 1'b1;
                                cnt   <= 4'd0;
                                state <= S_RACK;
                            end else begin
                                sda_o <= txsh[7];
                                txsh  <= {txsh[6:0], 1'b0};
                                cnt   <= cnt + 4'd1;
                            end
                        end
                    end

                    S_RACK: begin
                        if (scl_rise) begin
                            ackm <= ~sda_f;
                        end else if (scl_fall) begin
                            if (ackm) begin
                                sda_o   <= rdval[7];
                                txsh    <= {rdval[6:0], 1'b0};
                                pointer <= pointer + 8'd1;
                                cnt     <= 4'd1;
                                state   <= S_TX;
                            end else begin
                                sda_o <= 1'b1;
                                state <= S_IDLE;
                            end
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
