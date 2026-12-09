module i2c_glitch_filter (
    input  logic clk,
    input  logic rst,
    input  logic x,
    output logic f
);
    logic       s1;
    logic       s2;
    logic [2:0] cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            s1  <= 1'b1;
            s2  <= 1'b1;
            f   <= 1'b1;
            cnt <= 3'd0;
        end else begin
            s1 <= x;
            s2 <= s1;
            if (s2 == f) begin
                cnt <= 3'd0;
            end else if (cnt == 3'd4) begin
                f   <= s2;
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
        S_IDLE,
        S_RX,
        S_TX,
        S_ACK1,
        S_ACK2,
        S_ACK3,
        S_DEAD
    } state_t;

    state_t state;

    // Filtered inputs
    logic scl_f;
    logic sda_f;
    logic scl_q;
    logic sda_q;

    i2c_glitch_filter u_scl_filt (.clk(clk), .rst(rst), .x(scl),   .f(scl_f));
    i2c_glitch_filter u_sda_filt (.clk(clk), .rst(rst), .x(sda_i), .f(sda_f));

    always_ff @(posedge clk) begin
        scl_q <= scl_f;
        sda_q <= sda_f;
    end

    logic scl_rise;
    logic scl_fall;
    logic start_ev;
    logic stop_ev;

    always_comb begin
        scl_rise = scl_f & ~scl_q;
        scl_fall = ~scl_f & scl_q;
        start_ev = ~sda_f & sda_q & scl_f;
        stop_ev  = sda_f & ~sda_q & scl_f;
    end

    // Datapath registers
    logic [7:0] sh;
    logic [3:0] cnt;
    logic       isaddr;
    logic       rd;
    logic       first;
    logic       ackm;
    logic [7:0] ptr;
    logic [7:0] r0;
    logic [7:0] r1;
    logic [7:0] r2;
    logic [7:0] r3;

    logic [7:0] rxb;
    logic [7:0] rdval;

    assign reg0_o = r0;
    assign reg1_o = r1;
    assign reg2_o = r2;
    assign reg3_o = r3;

    always_comb begin
        rxb = {sh[6:0], sda_f};
    end

    // Read value of the register selected by the pointer
    always_comb begin
        if (ptr[7:3] != 5'd0) begin
            rdval = 8'h00;
        end else begin
            case (ptr[2:0])
                3'd0:    rdval = r0;
                3'd1:    rdval = r1;
                3'd2:    rdval = r2;
                3'd3:    rdval = r3;
                3'd4:    rdval = reg4_i;
                3'd5:    rdval = reg5_i;
                3'd6:    rdval = reg6_i;
                default: rdval = reg7_i;
            endcase
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state  <= S_IDLE;
            sda_o  <= 1'b1;
            ptr    <= 8'd0;
            r0     <= 8'd0;
            r1     <= 8'd0;
            r2     <= 8'd0;
            r3     <= 8'd0;
            sh     <= 8'd0;
            cnt    <= 4'd0;
            isaddr <= 1'b0;
            rd     <= 1'b0;
            first  <= 1'b0;
            ackm   <= 1'b0;
        end else if (start_ev) begin
            state  <= S_RX;
            cnt    <= 4'd0;
            isaddr <= 1'b1;
            first  <= 1'b0;
        end else if (stop_ev) begin
            state  <= S_IDLE;
        end else begin
            case (state)
                S_IDLE, S_DEAD: begin
                    // Nothing to do; sda_o remains released
                end

                S_RX: begin
                    if (scl_rise) begin
                        sh <= rxb;
                        if (cnt == 4'd7) begin
                            cnt   <= 4'd0;
                            state <= S_ACK1;
                            if (isaddr) begin
                                if (rxb[7:1] == 7'h3C) begin
                                    rd <= rxb[0];
                                end else begin
                                    state <= S_DEAD;
                                end
                            end else if (first) begin
                                ptr   <= rxb;
                                first <= 1'b0;
                            end else begin
                                if (ptr[7:2] == 6'd0) begin
                                    case (ptr[1:0])
                                        2'd0:    r0 <= rxb;
                                        2'd1:    r1 <= rxb;
                                        2'd2:    r2 <= rxb;
                                        default: r3 <= rxb;
                                    endcase
                                end
                                ptr <= ptr + 8'd1;
                            end
                        end else begin
                            cnt <= cnt + 4'd1;
                        end
                    end
                end

                S_ACK1: begin
                    // Acknowledge: drive low during the low phase before the 9th pulse
                    if (scl_fall) begin
                        sda_o <= 1'b0;
                        state <= S_ACK2;
                    end
                end

                S_ACK2: begin
                    // 9th pulse high phase
                    if (scl_rise) begin
                        if (rd && !isaddr) begin
                            ackm <= ~sda_f;
                            ptr  <= ptr + 8'd1;
                        end
                        state <= S_ACK3;
                    end
                end

                S_ACK3: begin
                    // Low phase after the 9th pulse: release and continue
                    if (scl_fall) begin
                        sda_o <= 1'b1;
                        cnt   <= 4'd0;
                        if (isaddr) begin
                            isaddr <= 1'b0;
                            if (rd) begin
                                sh    <= {rdval[6:0], 1'b0};
                                sda_o <= rdval[7];
                                state <= S_TX;
                            end else begin
                                first <= 1'b1;
                                state <= S_RX;
                            end
                        end else if (rd) begin
                            if (ackm) begin
                                sh    <= {rdval[6:0], 1'b0};
                                sda_o <= rdval[7];
                                state <= S_TX;
                            end else begin
                                state <= S_DEAD;
                            end
                        end else begin
                            state <= S_RX;
                        end
                    end
                end

                S_TX: begin
                    if (scl_fall) begin
                        if (cnt == 4'd8) begin
                            sda_o <= 1'b1;
                            state <= S_ACK2;
                        end else begin
                            sda_o <= sh[7];
                            sh    <= {sh[6:0], 1'b0};
                        end
                    end else if (scl_rise) begin
                        cnt <= cnt + 4'd1;
                    end
                end

                default: begin
                    state <= S_IDLE;
                end
            endcase
        end
    end

endmodule
