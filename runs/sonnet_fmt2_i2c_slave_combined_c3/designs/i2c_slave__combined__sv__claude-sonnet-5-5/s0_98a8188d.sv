module i2c_filt (
    input  logic clk,
    input  logic rst,
    input  logic din,
    output logic dout
);
    // 2-FF synchronizer followed by a filter: the output only changes after
    // the synchronized input has differed from it for 6 consecutive cycles.
    logic s1, s2;
    logic [2:0] cnt;
    always_ff @(posedge clk) begin
        if (rst) begin
            s1   <= 1'b1;
            s2   <= 1'b1;
            cnt  <= 3'd0;
            dout <= 1'b1;
        end else begin
            s1 <= din;
            s2 <= s1;
            if (s2 != dout) begin
                if (cnt == 3'd5) begin
                    dout <= s2;
                    cnt  <= 3'd0;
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
    typedef enum logic [2:0] {M_IGN, M_ADDR, M_WPTR, M_WDAT, M_RD} mode_t;

    logic scl_f, sda_f;
    logic scl_p, sda_p;

    i2c_filt u_fscl (.clk(clk), .rst(rst), .din(scl),   .dout(scl_f));
    i2c_filt u_fsda (.clk(clk), .rst(rst), .din(sda_i), .dout(sda_f));

    logic scl_rise, scl_fall, start_c, stop_c;
    assign scl_rise = scl_f & ~scl_p;
    assign scl_fall = ~scl_f & scl_p;
    assign start_c  = scl_f & sda_p & ~sda_f;
    assign stop_c   = scl_f & ~sda_p & sda_f;

    mode_t       mode;
    logic [3:0]  bc;
    logic [7:0]  sh;
    logic [7:0]  txb;
    logic [7:0]  ptr;
    logic        mack;

    logic [7:0] rd_val;
    always_comb begin
        case (ptr)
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
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_p  <= 1'b1;
            sda_p  <= 1'b1;
            sda_o  <= 1'b1;
            mode   <= M_IGN;
            bc     <= 4'd0;
            sh     <= 8'd0;
            txb    <= 8'd0;
            ptr    <= 8'd0;
            mack   <= 1'b0;
            reg0_o <= 8'd0;
            reg1_o <= 8'd0;
            reg2_o <= 8'd0;
            reg3_o <= 8'd0;
        end else begin
            scl_p <= scl_f;
            sda_p <= sda_f;

            if (start_c) begin
                mode  <= M_ADDR;
                bc    <= 4'd0;
                sda_o <= 1'b1;
            end else if (stop_c) begin
                mode  <= M_IGN;
                bc    <= 4'd0;
                sda_o <= 1'b1;
            end else if (scl_rise) begin
                if (bc < 4'd8) begin
                    sh <= {sh[6:0], sda_f};
                end else if (bc == 4'd8) begin
                    mack <= ~sda_f;
                end
                if (bc < 4'd9) bc <= bc + 4'd1;
            end else if (scl_fall) begin
                if (bc == 4'd8) begin
                    case (mode)
                        M_ADDR: begin
                            if (sh[7:1] == 7'h3C) begin
                                sda_o <= 1'b0;
                                mode  <= sh[0] ? M_RD : M_WPTR;
                                mack  <= 1'b1;
                            end else begin
                                sda_o <= 1'b1;
                                mode  <= M_IGN;
                            end
                        end
                        M_WPTR: begin
                            sda_o <= 1'b0;
                            ptr   <= sh;
                            mode  <= M_WDAT;
                        end
                        M_WDAT: begin
                            sda_o <= 1'b0;
                            ptr   <= ptr + 8'd1;
                            case (ptr)
                                8'd0: reg0_o <= sh;
                                8'd1: reg1_o <= sh;
                                8'd2: reg2_o <= sh;
                                8'd3: reg3_o <= sh;
                                default: ;
                            endcase
                        end
                        M_RD: begin
                            sda_o <= 1'b1;
                        end
                        default: begin
                            sda_o <= 1'b1;
                        end
                    endcase
                end else if (bc == 4'd9) begin
                    bc <= 4'd0;
                    if (mode == M_RD) begin
                        if (mack) begin
                            txb   <= rd_val;
                            sda_o <= rd_val[7];
                            ptr   <= ptr + 8'd1;
                        end else begin
                            mode  <= M_IGN;
                            sda_o <= 1'b1;
                        end
                    end else begin
                        sda_o <= 1'b1;
                    end
                end else begin
                    if (mode == M_RD && bc != 4'd0) begin
                        sda_o <= txb[3'd7 - bc[2:0]];
                    end
                end
            end
        end
    end
endmodule
