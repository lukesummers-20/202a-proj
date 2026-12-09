module i2c_filt #(
    parameter int N = 5
) (
    input  logic clk,
    input  logic rst,
    input  logic in,
    output logic out
);
    logic [2:0] cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            out <= 1'b1;
            cnt <= '0;
        end else if (in == out) begin
            cnt <= '0;
        end else if (cnt == 3'(N-1)) begin
            out <= in;
            cnt <= '0;
        end else begin
            cnt <= cnt + 3'd1;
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
        S_ADDR,
        S_AACK,
        S_WDATA,
        S_WACK,
        S_RDATA,
        S_RACK
    } state_t;

    state_t     st;
    logic       scl_f, sda_f;      // filtered inputs
    logic       scl_p, sda_p;      // previous filtered values
    logic [7:0] shreg;
    logic [7:0] txbyte;
    logic [7:0] txsh;
    logic [3:0] cnt;
    logic [7:0] ptr;
    logic       rw;
    logic       first;
    logic       ack_in;
    logic [7:0] rdval;
    logic       start_ev, stop_ev, rise_ev, fall_ev;

    i2c_filt #(.N(5)) u_scl_filt (.clk(clk), .rst(rst), .in(scl),   .out(scl_f));
    i2c_filt #(.N(5)) u_sda_filt (.clk(clk), .rst(rst), .in(sda_i), .out(sda_f));

    always_comb begin
        start_ev = sda_p & ~sda_f & scl_f;
        stop_ev  = ~sda_p & sda_f & scl_f;
        rise_ev  = ~scl_p & scl_f;
        fall_ev  = scl_p & ~scl_f;
    end

    always_comb begin
        if (ptr[7:3] != 5'd0) begin
            rdval = 8'h00;
        end else begin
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
        if (rst) begin
            st     <= S_IDLE;
            sda_o  <= 1'b1;
            scl_p  <= 1'b1;
            sda_p  <= 1'b1;
            shreg  <= '0;
            txbyte <= '0;
            txsh   <= '0;
            cnt    <= '0;
            ptr    <= '0;
            rw     <= 1'b0;
            first  <= 1'b1;
            ack_in <= 1'b1;
            reg0_o <= '0;
            reg1_o <= '0;
            reg2_o <= '0;
            reg3_o <= '0;
        end else begin
            scl_p <= scl_f;
            sda_p <= sda_f;

            if (start_ev) begin
                st    <= S_ADDR;
                cnt   <= '0;
                sda_o <= 1'b1;
            end else if (stop_ev) begin
                st    <= S_IDLE;
                sda_o <= 1'b1;
            end else if (rise_ev) begin
                case (st)
                    S_ADDR, S_WDATA: begin
                        shreg <= {shreg[6:0], sda_f};
                        cnt   <= cnt + 4'd1;
                    end
                    S_RACK: begin
                        ack_in <= sda_f;
                    end
                    default: ;
                endcase
            end else if (fall_ev) begin
                case (st)
                    S_ADDR: begin
                        if (cnt == 4'd8) begin
                            if (shreg[7:1] == 7'h3C) begin
                                rw    <= shreg[0];
                                sda_o <= 1'b0;
                                st    <= S_AACK;
                            end else begin
                                sda_o <= 1'b1;
                                st    <= S_IDLE;
                            end
                        end
                    end

                    S_AACK: begin
                        cnt   <= '0;
                        first <= 1'b1;
                        if (rw) begin
                            // start sending first byte of read transfer
                            txbyte <= rdval;
                            ptr    <= ptr + 8'd1;
                            sda_o  <= rdval[7];
                            txsh   <= {rdval[6:0], 1'b0};
                            cnt    <= 4'd1;
                            st     <= S_RDATA;
                        end else begin
                            sda_o <= 1'b1;
                            st    <= S_WDATA;
                        end
                    end

                    S_WDATA: begin
                        if (cnt == 4'd8) begin
                            if (first) begin
                                ptr   <= shreg;
                                first <= 1'b0;
                            end else begin
                                ptr <= ptr + 8'd1;
                                if (ptr[7:2] == 6'd0) begin
                                    case (ptr[1:0])
                                        2'd0: reg0_o <= shreg;
                                        2'd1: reg1_o <= shreg;
                                        2'd2: reg2_o <= shreg;
                                        default: reg3_o <= shreg;
                                    endcase
                                end
                            end
                            sda_o <= 1'b0;
                            st    <= S_WACK;
                        end
                    end

                    S_WACK: begin
                        sda_o <= 1'b1;
                        cnt   <= '0;
                        st    <= S_WDATA;
                    end

                    S_RDATA: begin
                        if (cnt == 4'd8) begin
                            sda_o <= 1'b1;
                            st    <= S_RACK;
                        end else begin
                            sda_o <= txsh[7];
                            txsh  <= {txsh[6:0], 1'b0};
                            cnt   <= cnt + 4'd1;
                        end
                    end

                    S_RACK: begin
                        if (!ack_in) begin
                            // master acknowledged: send next byte
                            txbyte <= rdval;
                            ptr    <= ptr + 8'd1;
                            sda_o  <= rdval[7];
                            txsh   <= {rdval[6:0], 1'b0};
                            cnt    <= 4'd1;
                            st     <= S_RDATA;
                        end else begin
                            sda_o <= 1'b1;
                            st    <= S_IDLE;
                        end
                    end

                    default: ;
                endcase
            end
        end
    end

endmodule
