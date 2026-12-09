module i2c_glitch_filter (
    input  logic clk,
    input  logic rst,
    input  logic d,
    output logic q
);
    logic [2:0] cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            q   <= 1'b1;
            cnt <= 3'd0;
        end else begin
            if (d == q) begin
                cnt <= 3'd0;
            end else if (cnt == 3'd4) begin
                q   <= d;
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
        S_ACKD,
        S_ACK,
        S_TXB,
        S_TXACK
    } state_t;

    state_t state;

    logic       scl_f, sda_f;   // filtered lines
    logic       scl_p, sda_p;   // previous filtered values
    logic       start_ev, stop_ev, r_ev, f_ev;
    logic [3:0] cnt;
    logic [7:0] shreg;
    logic [7:0] ptr;
    logic       is_addr;
    logic       wfirst;
    logic [7:0] rdata;

    i2c_glitch_filter u_filt_scl (.clk(clk), .rst(rst), .d(scl),   .q(scl_f));
    i2c_glitch_filter u_filt_sda (.clk(clk), .rst(rst), .d(sda_i), .q(sda_f));

    always_comb begin
        start_ev = sda_p & ~sda_f & scl_f;
        stop_ev  = ~sda_p & sda_f & scl_f;
        r_ev     = ~scl_p & scl_f;
        f_ev     = scl_p & ~scl_f;
    end

    // Register read mux selected by pointer
    always_comb begin
        case (ptr)
            8'd0:    rdata = reg0_o;
            8'd1:    rdata = reg1_o;
            8'd2:    rdata = reg2_o;
            8'd3:    rdata = reg3_o;
            8'd4:    rdata = reg4_i;
            8'd5:    rdata = reg5_i;
            8'd6:    rdata = reg6_i;
            8'd7:    rdata = reg7_i;
            default: rdata = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state   <= S_IDLE;
            sda_o   <= 1'b1;
            scl_p   <= 1'b1;
            sda_p   <= 1'b1;
            cnt     <= 4'd0;
            shreg   <= 8'd0;
            ptr     <= 8'd0;
            is_addr <= 1'b0;
            wfirst  <= 1'b0;
            reg0_o  <= 8'd0;
            reg1_o  <= 8'd0;
            reg2_o  <= 8'd0;
            reg3_o  <= 8'd0;
        end else begin
            scl_p <= scl_f;
            sda_p <= sda_f;

            if (start_ev) begin
                state   <= S_RX;
                cnt     <= 4'd0;
                is_addr <= 1'b1;
            end else if (stop_ev) begin
                state <= S_IDLE;
                sda_o <= 1'b1;
            end else begin
                case (state)
                    S_IDLE: begin
                        // waiting for START
                    end

                    S_RX: begin
                        if (r_ev) begin
                            shreg <= {shreg[6:0], sda_f};
                            if (cnt == 4'd7) begin
                                cnt   <= 4'd0;
                                state <= S_ACKD;
                            end else begin
                                cnt <= cnt + 4'd1;
                            end
                        end else if (f_ev) begin
                            sda_o <= 1'b1;
                        end
                    end

                    S_ACKD: begin
                        if (f_ev) begin
                            if (is_addr && (shreg[7:1] != 7'h3C)) begin
                                sda_o <= 1'b1;
                                state <= S_IDLE;
                            end else begin
                                sda_o <= 1'b0;
                                state <= S_ACK;
                            end
                        end
                    end

                    S_ACK: begin
                        if (r_ev) begin
                            if (is_addr) begin
                                is_addr <= 1'b0;
                                cnt     <= 4'd0;
                                if (shreg[0]) begin
                                    // read transfer
                                    ptr   <= ptr + 8'd1;
                                    shreg <= rdata;
                                    state <= S_TXB;
                                end else begin
                                    // write transfer
                                    wfirst <= 1'b1;
                                    state  <= S_RX;
                                end
                            end else begin
                                cnt   <= 4'd0;
                                state <= S_RX;
                                if (wfirst) begin
                                    ptr    <= shreg;
                                    wfirst <= 1'b0;
                                end else begin
                                    ptr <= ptr + 8'd1;
                                    if (ptr < 8'd4) begin
                                        case (ptr[1:0])
                                            2'd0: reg0_o <= shreg;
                                            2'd1: reg1_o <= shreg;
                                            2'd2: reg2_o <= shreg;
                                            default: reg3_o <= shreg;
                                        endcase
                                    end
                                end
                            end
                        end
                    end

                    S_TXB: begin
                        if (f_ev) begin
                            if (cnt < 4'd8) begin
                                sda_o <= shreg[7];
                                shreg <= {shreg[6:0], 1'b0};
                                cnt   <= cnt + 4'd1;
                            end else begin
                                sda_o <= 1'b1;
                                cnt   <= 4'd0;
                                state <= S_TXACK;
                            end
                        end
                    end

                    S_TXACK: begin
                        if (r_ev) begin
                            if (!sda_f) begin
                                // master acknowledged: send next byte
                                ptr   <= ptr + 8'd1;
                                shreg <= rdata;
                                state <= S_TXB;
                            end else begin
                                state <= S_IDLE;
                            end
                        end
                    end

                    default: state <= S_IDLE;
                endcase
            end
        end
    end

endmodule
