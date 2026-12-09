module i2c_filt (
    input  logic clk,
    input  logic rst,
    input  logic d,
    output logic q
);
    logic s1, s2;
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
    typedef enum logic [2:0] {
        S_IGN  = 3'd0,
        S_RX   = 3'd1,
        S_ACK  = 3'd2,
        S_TX   = 3'd3,
        S_MACK = 3'd4
    } state_t;

    state_t state;

    logic scl_f, sda_f;
    logic scl_p, sda_p;

    i2c_filt u_fscl (.clk(clk), .rst(rst), .d(scl),   .q(scl_f));
    i2c_filt u_fsda (.clk(clk), .rst(rst), .d(sda_i), .q(sda_f));

    logic scl_rise, scl_fall, start_c, stop_c;
    always_comb begin
        scl_rise = scl_f & ~scl_p;
        scl_fall = ~scl_f & scl_p;
        start_c  = scl_f & sda_p & ~sda_f;
        stop_c   = scl_f & ~sda_p & sda_f;
    end

    logic [7:0] ptr;
    logic [7:0] shift;
    logic [3:0] cnt;
    logic       first;
    logic       rw;        // 1 = read
    logic       ptr_next;
    logic       mack_n;

    logic [7:0] rdval;
    always_comb begin
        rdval = 8'h00;
        if (ptr[7:3] == 5'd0) begin
            case (ptr[2:0])
                3'd0: rdval = reg0_o;
                3'd1: rdval = reg1_o;
                3'd2: rdval = reg2_o;
                3'd3: rdval = reg3_o;
                3'd4: rdval = reg4_i;
                3'd5: rdval = reg5_i;
                3'd6: rdval = reg6_i;
                default: rdval = reg7_i;
            endcase
        end
    end

    always_ff @(posedge clk) begin
        scl_p <= scl_f;
        sda_p <= sda_f;
        if (rst) begin
            state    <= S_IGN;
            sda_o    <= 1'b1;
            ptr      <= 8'd0;
            shift    <= 8'd0;
            cnt      <= 4'd0;
            first    <= 1'b0;
            rw       <= 1'b0;
            ptr_next <= 1'b0;
            mack_n   <= 1'b1;
            reg0_o   <= 8'd0;
            reg1_o   <= 8'd0;
            reg2_o   <= 8'd0;
            reg3_o   <= 8'd0;
            scl_p    <= 1'b1;
            sda_p    <= 1'b1;
        end else begin
            if (start_c) begin
                state    <= S_RX;
                cnt      <= 4'd0;
                first    <= 1'b1;
                sda_o    <= 1'b1;
                ptr_next <= 1'b0;
            end else if (stop_c) begin
                state <= S_IGN;
                sda_o <= 1'b1;
            end else begin
                case (state)
                    S_IGN: begin
                        sda_o <= 1'b1;
                    end
                    S_RX: begin
                        if (scl_rise && cnt < 4'd8) begin
                            shift <= {shift[6:0], sda_f};
                            cnt   <= cnt + 4'd1;
                        end else if (scl_fall && cnt == 4'd8) begin
                            if (first) begin
                                first <= 1'b0;
                                if (shift[7:1] == 7'h3C) begin
                                    rw       <= shift[0];
                                    ptr_next <= ~shift[0];
                                    sda_o    <= 1'b0;
                                    state    <= S_ACK;
                                end else begin
                                    sda_o <= 1'b1;
                                    state <= S_IGN;
                                end
                            end else begin
                                if (ptr_next) begin
                                    ptr      <= shift;
                                    ptr_next <= 1'b0;
                                end else begin
                                    case (ptr)
                                        8'd0: reg0_o <= shift;
                                        8'd1: reg1_o <= shift;
                                        8'd2: reg2_o <= shift;
                                        8'd3: reg3_o <= shift;
                                        default: ;
                                    endcase
                                    ptr <= ptr + 8'd1;
                                end
                                sda_o <= 1'b0;
                                state <= S_ACK;
                            end
                        end
                    end
                    S_ACK: begin
                        if (scl_fall) begin
                            cnt <= 4'd0;
                            if (rw) begin
                                shift <= rdval;
                                sda_o <= rdval[7];
                                state <= S_TX;
                            end else begin
                                sda_o <= 1'b1;
                                state <= S_RX;
                            end
                        end
                    end
                    S_TX: begin
                        if (scl_rise) begin
                            if (cnt < 4'd8) cnt <= cnt + 4'd1;
                        end else if (scl_fall) begin
                            if (cnt == 4'd8) begin
                                sda_o  <= 1'b1;
                                state  <= S_MACK;
                                ptr    <= ptr + 8'd1;
                                cnt    <= 4'd0;
                                mack_n <= 1'b1;
                            end else begin
                                sda_o <= shift[6];
                                shift <= {shift[6:0], 1'b0};
                            end
                        end
                    end
                    S_MACK: begin
                        if (scl_rise) begin
                            mack_n <= sda_f;
                        end else if (scl_fall) begin
                            if (!mack_n) begin
                                shift <= rdval;
                                sda_o <= rdval[7];
                                cnt   <= 4'd0;
                                state <= S_TX;
                            end else begin
                                sda_o <= 1'b1;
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
    end
endmodule
