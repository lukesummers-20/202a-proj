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
    typedef enum logic [2:0] {S_IDLE, S_RX, S_ACKD, S_TX, S_TXACK} state_t;

    state_t state;

    logic scl_f, sda_f;
    logic scl_p, sda_p;

    logic scl_rise, scl_fall, bus_start, bus_stop;

    logic [3:0] cnt;
    logic [7:0] shreg;
    logic [7:0] txsh;
    logic [7:0] ptr;
    logic       in_addr;
    logic       ackaddr;
    logic       rw;
    logic       first;
    logic       ackbit;
    logic [7:0] rd_byte;

    i2c_glitch_filter u_scl (.clk(clk), .rst(rst), .d(scl),   .q(scl_f));
    i2c_glitch_filter u_sda (.clk(clk), .rst(rst), .d(sda_i), .q(sda_f));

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
        scl_rise  = scl_f & ~scl_p;
        scl_fall  = ~scl_f & scl_p;
        bus_start = scl_f & sda_p & ~sda_f;
        bus_stop  = scl_f & ~sda_p & sda_f;
    end

    // Register read mux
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
            state   <= S_IDLE;
            sda_o   <= 1'b1;
            ptr     <= 8'd0;
            reg0_o  <= 8'd0;
            reg1_o  <= 8'd0;
            reg2_o  <= 8'd0;
            reg3_o  <= 8'd0;
            cnt     <= 4'd0;
            shreg   <= 8'd0;
            txsh    <= 8'd0;
            in_addr <= 1'b0;
            ackaddr <= 1'b0;
            rw      <= 1'b0;
            first   <= 1'b0;
            ackbit  <= 1'b1;
        end else if (bus_start) begin
            state   <= S_RX;
            cnt     <= 4'd0;
            in_addr <= 1'b1;
            ackaddr <= 1'b0;
            sda_o   <= 1'b1;
        end else if (bus_stop) begin
            state   <= S_IDLE;
            sda_o   <= 1'b1;
        end else begin
            case (state)
                S_IDLE: begin
                    sda_o <= 1'b1;
                end

                // Receiving a byte from the master (address or data)
                S_RX: begin
                    if (scl_rise && cnt < 4'd8) begin
                        shreg <= {shreg[6:0], sda_f};
                        cnt   <= cnt + 4'd1;
                    end else if (scl_fall && cnt == 4'd8) begin
                        if (in_addr) begin
                            if (shreg[7:1] == 7'h3C) begin
                                rw      <= shreg[0];
                                in_addr <= 1'b0;
                                ackaddr <= 1'b1;
                                first   <= 1'b1;
                                sda_o   <= 1'b0;
                                state   <= S_ACKD;
                            end else begin
                                sda_o <= 1'b1;
                                state <= S_IDLE;
                            end
                        end else begin
                            sda_o   <= 1'b0;
                            ackaddr <= 1'b0;
                            state   <= S_ACKD;
                            if (first) begin
                                ptr   <= shreg;
                                first <= 1'b0;
                            end else begin
                                ptr <= ptr + 8'd1;
                                case (ptr)
                                    8'd0: reg0_o <= shreg;
                                    8'd1: reg1_o <= shreg;
                                    8'd2: reg2_o <= shreg;
                                    8'd3: reg3_o <= shreg;
                                    default: ;
                                endcase
                            end
                        end
                    end
                end

                // Device acknowledge bit: released again at the end of pulse 9
                S_ACKD: begin
                    if (scl_fall) begin
                        cnt <= 4'd0;
                        if (ackaddr && rw) begin
                            sda_o   <= rd_byte[7];
                            txsh    <= {rd_byte[6:0], 1'b0};
                            ptr     <= ptr + 8'd1;
                            ackaddr <= 1'b0;
                            state   <= S_TX;
                        end else begin
                            sda_o   <= 1'b1;
                            ackaddr <= 1'b0;
                            state   <= S_RX;
                        end
                    end
                end

                // Transmitting a byte to the master
                S_TX: begin
                    if (scl_rise) begin
                        if (cnt < 4'd8) cnt <= cnt + 4'd1;
                    end else if (scl_fall) begin
                        if (cnt == 4'd8) begin
                            sda_o <= 1'b1;
                            state <= S_TXACK;
                        end else begin
                            sda_o <= txsh[7];
                            txsh  <= {txsh[6:0], 1'b0};
                        end
                    end
                end

                // Master acknowledge bit of a transmitted byte
                S_TXACK: begin
                    if (scl_rise) begin
                        ackbit <= sda_f;
                    end else if (scl_fall) begin
                        if (ackbit == 1'b0) begin
                            sda_o <= rd_byte[7];
                            txsh  <= {rd_byte[6:0], 1'b0};
                            ptr   <= ptr + 8'd1;
                            cnt   <= 4'd0;
                            state <= S_TX;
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

endmodule
