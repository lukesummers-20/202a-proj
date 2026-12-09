module i2c_deb (
    input  logic clk,
    input  logic rst,
    input  logic d,
    output logic q
);
    // Two-flop synchronizer followed by a glitch filter.
    // A level change is accepted only after 5 consecutive clk samples
    // disagree with the current stable value, so pulses of 4 clk cycles
    // or fewer are ignored.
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

    typedef enum logic [3:0] {
        S_IDLE     = 4'd0,
        S_ADDR_RX  = 4'd1,
        S_ADDR_ACK = 4'd2,
        S_ADDR_ACKH= 4'd3,
        S_RX_BYTE  = 4'd4,
        S_RX_ACK   = 4'd5,
        S_RX_ACKH  = 4'd6,
        S_TX_BYTE  = 4'd7,
        S_TX_ACK   = 4'd8
    } state_t;

    logic scl_s, sda_s;
    logic scl_q, sda_q;
    logic scl_rise, scl_fall, start_ev, stop_ev;

    state_t      state;
    logic [7:0]  sr;
    logic [3:0]  cnt;
    logic [7:0]  ptr;
    logic        have_ptr;
    logic        rw;

    i2c_deb u_deb_scl (.clk(clk), .rst(rst), .d(scl),   .q(scl_s));
    i2c_deb u_deb_sda (.clk(clk), .rst(rst), .d(sda_i), .q(sda_s));

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_q <= 1'b1;
            sda_q <= 1'b1;
        end else begin
            scl_q <= scl_s;
            sda_q <= sda_s;
        end
    end

    always_comb begin
        scl_rise = scl_s & ~scl_q;
        scl_fall = ~scl_s & scl_q;
        start_ev = ~sda_s & sda_q & scl_s;
        stop_ev  = sda_s & ~sda_q & scl_s;
    end

    function automatic logic [7:0] rd_val(input logic [7:0] p);
        case (p)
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
    endfunction

    always_ff @(posedge clk) begin
        if (rst) begin
            state    <= S_IDLE;
            sda_o    <= 1'b1;
            sr       <= 8'h00;
            cnt      <= 4'd0;
            ptr      <= 8'h00;
            have_ptr <= 1'b0;
            rw       <= 1'b0;
            reg0_o   <= 8'h00;
            reg1_o   <= 8'h00;
            reg2_o   <= 8'h00;
            reg3_o   <= 8'h00;
        end else if (start_ev) begin
            state    <= S_ADDR_RX;
            cnt      <= 4'd0;
            have_ptr <= 1'b0;
        end else if (stop_ev) begin
            state    <= S_IDLE;
        end else begin
            case (state)
                S_IDLE: begin
                    // ignore everything until START
                end

                S_ADDR_RX: begin
                    if (scl_rise) begin
                        sr  <= {sr[6:0], sda_s};
                        cnt <= cnt + 4'd1;
                        if (cnt == 4'd7) state <= S_ADDR_ACK;
                    end
                end

                S_ADDR_ACK: begin
                    if (scl_fall) begin
                        if (sr[7:1] == 7'h3C) begin
                            sda_o <= 1'b0;
                            rw    <= sr[0];
                            state <= S_ADDR_ACKH;
                        end else begin
                            sda_o <= 1'b1;
                            state <= S_IDLE;
                        end
                    end
                end

                S_ADDR_ACKH: begin
                    if (scl_fall) begin
                        if (rw) begin
                            sda_o <= rd_val(ptr) [7];
                            sr    <= {rd_val(ptr) [6:0], 1'b0};
                            ptr   <= ptr + 8'd1;
                            cnt   <= 4'd1;
                            state <= S_TX_BYTE;
                        end else begin
                            sda_o <= 1'b1;
                            cnt   <= 4'd0;
                            state <= S_RX_BYTE;
                        end
                    end
                end

                S_RX_BYTE: begin
                    if (scl_rise) begin
                        sr  <= {sr[6:0], sda_s};
                        cnt <= cnt + 4'd1;
                        if (cnt == 4'd7) state <= S_RX_ACK;
                    end
                end

                S_RX_ACK: begin
                    if (scl_fall) begin
                        sda_o <= 1'b0;
                        state <= S_RX_ACKH;
                        if (!have_ptr) begin
                            ptr      <= sr;
                            have_ptr <= 1'b1;
                        end else begin
                            case (ptr)
                                8'd0: reg0_o <= sr;
                                8'd1: reg1_o <= sr;
                                8'd2: reg2_o <= sr;
                                8'd3: reg3_o <= sr;
                                default: ;
                            endcase
                            ptr <= ptr + 8'd1;
                        end
                    end
                end

                S_RX_ACKH: begin
                    if (scl_fall) begin
                        sda_o <= 1'b1;
                        cnt   <= 4'd0;
                        state <= S_RX_BYTE;
                    end
                end

                S_TX_BYTE: begin
                    if (scl_fall) begin
                        if (cnt == 4'd8) begin
                            sda_o <= 1'b1;
                            state <= S_TX_ACK;
                        end else begin
                            sda_o <= sr[7];
                            sr    <= {sr[6:0], 1'b0};
                            cnt   <= cnt + 4'd1;
                        end
                    end
                end

                S_TX_ACK: begin
                    if (scl_rise) begin
                        if (sda_s == 1'b0) begin
                            sr    <= rd_val(ptr);
                            ptr   <= ptr + 8'd1;
                            cnt   <= 4'd0;
                            state <= S_TX_BYTE;
                        end else begin
                            state <= S_IDLE;
                        end
                    end
                end

                default: state <= S_IDLE;
            endcase
        end
    end

endmodule
