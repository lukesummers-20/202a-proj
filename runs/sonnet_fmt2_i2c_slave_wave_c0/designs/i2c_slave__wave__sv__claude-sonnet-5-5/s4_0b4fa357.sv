module i2c_glitch_filter (
    input  logic clk,
    input  logic rst,
    input  logic din,
    output logic dout
);
    logic s1, s2;
    logic [2:0] cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            s1   <= din;
            s2   <= din;
            dout <= din;
            cnt  <= 3'd0;
        end else begin
            s1 <= din;
            s2 <= s1;
            if (s2 == dout) begin
                cnt <= 3'd0;
            end else if (cnt == 3'd4) begin
                dout <= s2;
                cnt  <= 3'd0;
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

    typedef enum logic [2:0] {S_IDLE, S_ADDR, S_WPTR, S_WDATA, S_RDATA} st_t;

    logic scl_f, sda_f;
    logic scl_d, sda_d;

    i2c_glitch_filter u_fscl (.clk(clk), .rst(rst), .din(scl),   .dout(scl_f));
    i2c_glitch_filter u_fsda (.clk(clk), .rst(rst), .din(sda_i), .dout(sda_f));

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_d <= scl;
            sda_d <= sda_i;
        end else begin
            scl_d <= scl_f;
            sda_d <= sda_f;
        end
    end

    logic scl_rise, scl_fall, start_c, stop_c;
    always_comb begin
        scl_rise = scl_f & ~scl_d;
        scl_fall = ~scl_f & scl_d;
        start_c  = scl_f & scl_d & sda_d & ~sda_f;
        stop_c   = scl_f & scl_d & ~sda_d & sda_f;
    end

    st_t        st;
    logic [3:0] cnt;
    logic [7:0] shift, tx, ptr;
    logic       nack, rw;

    logic [7:0] byte_in;
    logic [7:0] txs;
    logic [7:0] rdval;

    always_comb begin
        byte_in = {shift[6:0], sda_f};
        txs     = tx << cnt;
        case (ptr)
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
            st     <= S_IDLE;
            cnt    <= 4'd0;
            shift  <= 8'h00;
            tx     <= 8'h00;
            ptr    <= 8'h00;
            nack   <= 1'b0;
            rw     <= 1'b0;
            sda_o  <= 1'b1;
            reg0_o <= 8'h00;
            reg1_o <= 8'h00;
            reg2_o <= 8'h00;
            reg3_o <= 8'h00;
        end else begin
            if (start_c) begin
                st    <= S_ADDR;
                cnt   <= 4'd0;
                sda_o <= 1'b1;
            end else if (stop_c) begin
                st    <= S_IDLE;
                cnt   <= 4'd0;
                sda_o <= 1'b1;
            end else if (scl_rise) begin
                case (st)
                    S_ADDR, S_WPTR, S_WDATA: begin
                        if (cnt < 4'd8) begin
                            shift <= byte_in;
                            cnt   <= cnt + 4'd1;
                            if (cnt == 4'd7) begin
                                case (st)
                                    S_ADDR: begin
                                        if (byte_in[7:1] == 7'h3C) rw <= byte_in[0];
                                        else st <= S_IDLE;
                                    end
                                    S_WPTR: ptr <= byte_in;
                                    default: begin
                                        ptr <= ptr + 8'd1;
                                        case (ptr)
                                            8'd0: reg0_o <= byte_in;
                                            8'd1: reg1_o <= byte_in;
                                            8'd2: reg2_o <= byte_in;
                                            8'd3: reg3_o <= byte_in;
                                            default: ;
                                        endcase
                                    end
                                endcase
                            end
                        end else if (cnt == 4'd8) begin
                            cnt <= 4'd9;
                        end
                    end
                    S_RDATA: begin
                        if (cnt < 4'd8) begin
                            cnt <= cnt + 4'd1;
                            if (cnt == 4'd7) ptr <= ptr + 8'd1;
                        end else if (cnt == 4'd8) begin
                            nack <= sda_f;
                            cnt  <= 4'd9;
                        end
                    end
                    default: ;
                endcase
            end else if (scl_fall) begin
                case (st)
                    S_ADDR, S_WPTR, S_WDATA: begin
                        if (cnt == 4'd8) begin
                            sda_o <= 1'b0;
                        end else if (cnt == 4'd9) begin
                            cnt   <= 4'd0;
                            sda_o <= 1'b1;
                            if (st == S_ADDR) begin
                                if (rw) begin
                                    st    <= S_RDATA;
                                    tx    <= rdval;
                                    sda_o <= rdval[7];
                                end else begin
                                    st <= S_WPTR;
                                end
                            end else begin
                                st <= S_WDATA;
                            end
                        end
                    end
                    S_RDATA: begin
                        if (cnt >= 4'd1 && cnt <= 4'd7) begin
                            sda_o <= txs[7];
                        end else if (cnt == 4'd8) begin
                            sda_o <= 1'b1;
                        end else if (cnt == 4'd9) begin
                            cnt <= 4'd0;
                            if (nack) begin
                                st    <= S_IDLE;
                                sda_o <= 1'b1;
                            end else begin
                                tx    <= rdval;
                                sda_o <= rdval[7];
                            end
                        end
                    end
                    default: ;
                endcase
            end
        end
    end

endmodule
