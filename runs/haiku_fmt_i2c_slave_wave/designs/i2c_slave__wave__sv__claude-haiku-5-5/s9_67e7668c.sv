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
    typedef enum logic [2:0] {S_IDLE, S_ADDR, S_WDATA, S_RDATA, S_IGN} state_t;

    state_t     state;
    logic       scl_f;
    logic       sda_f;
    logic       scl_p;
    logic       sda_p;
    logic       scl_rise;
    logic       scl_fall;
    logic       start_ev;
    logic       stop_ev;
    logic [3:0] cnt;
    logic [7:0] sh;
    logic [7:0] txsh;
    logic [7:0] ptr;
    logic       wfirst;
    logic       ackm;
    logic [7:0] rdmux;

    i2c_glitch_filter u_scl (.clk(clk), .rst(rst), .d(scl),   .q(scl_f));
    i2c_glitch_filter u_sda (.clk(clk), .rst(rst), .d(sda_i), .q(sda_f));

    always_comb begin
        scl_rise = scl_f & ~scl_p;
        scl_fall = ~scl_f & scl_p;
        start_ev = sda_p & ~sda_f & scl_f;
        stop_ev  = ~sda_p & sda_f & scl_f;
    end

    // read multiplexer for the pointer
    always_comb begin
        case (ptr)
            8'd0:    rdmux = reg0_o;
            8'd1:    rdmux = reg1_o;
            8'd2:    rdmux = reg2_o;
            8'd3:    rdmux = reg3_o;
            8'd4:    rdmux = reg4_i;
            8'd5:    rdmux = reg5_i;
            8'd6:    rdmux = reg6_i;
            8'd7:    rdmux = reg7_i;
            default: rdmux = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state  <= S_IDLE;
            sda_o  <= 1'b1;
            cnt    <= 4'd0;
            sh     <= 8'd0;
            txsh   <= 8'd0;
            ptr    <= 8'd0;
            wfirst <= 1'b0;
            ackm   <= 1'b1;
            reg0_o <= 8'd0;
            reg1_o <= 8'd0;
            reg2_o <= 8'd0;
            reg3_o <= 8'd0;
            scl_p  <= 1'b1;
            sda_p  <= 1'b1;
        end else begin
            scl_p <= scl_f;
            sda_p <= sda_f;

            if (start_ev) begin
                state <= S_ADDR;
                cnt   <= 4'd0;
                sda_o <= 1'b1;
            end else if (stop_ev) begin
                state <= S_IDLE;
                cnt   <= 4'd0;
                sda_o <= 1'b1;
            end else begin
                case (state)
                    S_IDLE, S_IGN: begin
                        // nothing until the next START
                    end

                    S_ADDR, S_WDATA: begin
                        if (scl_rise) begin
                            if (cnt < 4'd8) sh <= {sh[6:0], sda_i};
                            cnt <= cnt + 4'd1;
                        end
                        if (scl_fall) begin
                            if (cnt == 4'd8) begin
                                if (state == S_ADDR) begin
                                    if (sh[7:1] == 7'h3C) begin
                                        sda_o <= 1'b0;          // acknowledge
                                    end else begin
                                        state <= S_IGN;          // not for us
                                    end
                                end else begin
                                    sda_o <= 1'b0;              // acknowledge data
                                    if (wfirst) begin
                                        ptr    <= sh;
                                        wfirst <= 1'b0;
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
                                end
                            end else if (cnt == 4'd9) begin
                                cnt <= 4'd0;
                                if (state == S_ADDR) begin
                                    if (sh[0]) begin
                                        // read: first data bit driven now
                                        state <= S_RDATA;
                                        sda_o <= rdmux[7];
                                        txsh  <= {rdmux[6:0], 1'b0};
                                        ptr   <= ptr + 8'd1;
                                    end else begin
                                        state  <= S_WDATA;
                                        wfirst <= 1'b1;
                                        sda_o  <= 1'b1;
                                    end
                                end else begin
                                    sda_o <= 1'b1;              // release after ACK
                                end
                            end
                        end
                    end

                    S_RDATA: begin
                        if (scl_rise) begin
                            cnt <= cnt + 4'd1;
                            if (cnt == 4'd8) ackm <= sda_i;     // master ACK/NACK
                        end
                        if (scl_fall) begin
                            if (cnt == 4'd8) begin
                                sda_o <= 1'b1;                  // release for master
                            end else if (cnt == 4'd9) begin
                                cnt <= 4'd0;
                                if (!ackm) begin
                                    sda_o <= rdmux[7];
                                    txsh  <= {rdmux[6:0], 1'b0};
                                    ptr   <= ptr + 8'd1;
                                end else begin
                                    sda_o <= 1'b1;
                                    state <= S_IGN;
                                end
                            end else if (cnt != 4'd0) begin
                                sda_o <= txsh[7];
                                txsh  <= {txsh[6:0], 1'b0};
                            end
                        end
                    end

                    default: state <= S_IDLE;
                endcase
            end
        end
    end
endmodule
