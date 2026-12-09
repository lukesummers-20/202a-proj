module i2c_glitch_filter (
    input  logic clk,
    input  logic rst,
    input  logic raw,
    output logic f
);
    logic       s1, s2;
    logic [2:0] cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            s1  <= 1'b1;
            s2  <= 1'b1;
            f   <= 1'b1;
            cnt <= 3'd0;
        end else begin
            s1 <= raw;
            s2 <= s1;
            if (s2 != f) begin
                if (cnt == 3'd4) begin
                    f   <= s2;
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
        S_IDLE  = 3'd0,
        S_ADDR  = 3'd1,
        S_ACKO  = 3'd2,
        S_ACKO2 = 3'd3,
        S_RX    = 3'd4,
        S_TX    = 3'd5,
        S_ACKI  = 3'd6
    } state_t;

    state_t     state;
    logic       scl_f, sda_f;
    logic       scl_p, sda_p;
    logic [7:0] rxsh, txsh, ptr;
    logic [2:0] cnt;
    logic       is_read, addr_phase, first;
    logic [7:0] byte_v;
    logic       sclrise, sclfall, start_ev, stop_ev;

    i2c_glitch_filter u_scl_filt (.clk(clk), .rst(rst), .raw(scl),   .f(scl_f));
    i2c_glitch_filter u_sda_filt (.clk(clk), .rst(rst), .raw(sda_i), .f(sda_f));

    assign byte_v = {rxsh[6:0], sda_f};

    always_comb begin
        sclrise  = scl_f & ~scl_p;
        sclfall  = ~scl_f & scl_p;
        start_ev = sda_p & ~sda_f & scl_f;
        stop_ev  = ~sda_p & sda_f & scl_f;
    end

    function automatic logic [7:0] rdval(input logic [7:0] p);
        case (p)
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
    endfunction

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_p      <= 1'b1;
            sda_p      <= 1'b1;
            state      <= S_IDLE;
            sda_o      <= 1'b1;
            reg0_o     <= 8'h00;
            reg1_o     <= 8'h00;
            reg2_o     <= 8'h00;
            reg3_o     <= 8'h00;
            ptr        <= 8'h00;
            cnt        <= 3'd0;
            rxsh       <= 8'h00;
            txsh       <= 8'h00;
            is_read    <= 1'b0;
            addr_phase <= 1'b0;
            first      <= 1'b0;
        end else begin
            scl_p <= scl_f;
            sda_p <= sda_f;

            if (start_ev) begin
                state      <= S_ADDR;
                cnt        <= 3'd0;
                addr_phase <= 1'b0;
            end else if (stop_ev) begin
                state <= S_IDLE;
            end else if (sclrise) begin
                case (state)
                    S_ADDR: begin
                        rxsh <= byte_v;
                        if (cnt == 3'd7) begin
                            cnt <= 3'd0;
                            if (byte_v[7:1] == 7'h3C) begin
                                is_read    <= sda_f;
                                addr_phase <= 1'b1;
                                state      <= S_ACKO;
                            end else begin
                                state <= S_IDLE;
                            end
                        end else begin
                            cnt <= cnt + 3'd1;
                        end
                    end

                    S_RX: begin
                        rxsh <= byte_v;
                        if (cnt == 3'd7) begin
                            cnt   <= 3'd0;
                            state <= S_ACKO;
                            first <= 1'b0;
                            if (first) begin
                                ptr <= byte_v;
                            end else begin
                                case (ptr)
                                    8'd0: reg0_o <= byte_v;
                                    8'd1: reg1_o <= byte_v;
                                    8'd2: reg2_o <= byte_v;
                                    8'd3: reg3_o <= byte_v;
                                    default: ;
                                endcase
                                ptr <= ptr + 8'd1;
                            end
                        end else begin
                            cnt <= cnt + 3'd1;
                        end
                    end

                    S_TX: begin
                        txsh <= txsh << 1;
                        if (cnt == 3'd7) begin
                            cnt   <= 3'd0;
                            state <= S_ACKI;
                        end else begin
                            cnt <= cnt + 3'd1;
                        end
                    end

                    S_ACKI: begin
                        if (sda_f == 1'b0) begin
                            txsh  <= rdval(ptr);
                            ptr   <= ptr + 8'd1;
                            cnt   <= 3'd0;
                            state <= S_TX;
                        end else begin
                            state <= S_IDLE;
                        end
                    end

                    default: ;
                endcase
            end else if (sclfall) begin
                case (state)
                    S_ADDR, S_IDLE, S_RX, S_ACKI: begin
                        sda_o <= 1'b1;
                    end

                    S_ACKO: begin
                        sda_o <= 1'b0;
                        state <= S_ACKO2;
                    end

                    S_ACKO2: begin
                        if (addr_phase && is_read) begin
                            sda_o <= rdval(ptr) [7];
                            txsh  <= rdval(ptr);
                            ptr   <= ptr + 8'd1;
                            cnt   <= 3'd0;
                            state <= S_TX;
                        end else begin
                            sda_o <= 1'b1;
                            cnt   <= 3'd0;
                            first <= addr_phase & ~is_read;
                            state <= S_RX;
                        end
                        addr_phase <= 1'b0;
                    end

                    S_TX: begin
                        sda_o <= txsh[7];
                    end

                    default: ;
                endcase
            end
        end
    end

endmodule
