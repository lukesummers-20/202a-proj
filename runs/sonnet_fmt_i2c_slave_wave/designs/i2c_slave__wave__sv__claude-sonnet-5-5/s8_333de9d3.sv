module i2c_glitch_filter (
    input  logic clk,
    input  logic rst,
    input  logic raw,
    output logic filt
);
    logic       s1, s2;
    logic [3:0] hist;

    always_ff @(posedge clk) begin
        if (rst) begin
            s1   <= 1'b1;
            s2   <= 1'b1;
            hist <= 4'b1111;
            filt <= 1'b1;
        end else begin
            s1   <= raw;
            s2   <= s1;
            hist <= {hist[2:0], s2};
            if (s2 && hist == 4'b1111)
                filt <= 1'b1;
            else if (!s2 && hist == 4'b0000)
                filt <= 1'b0;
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
        P_IGN,
        P_ADDR,
        P_WRPTR,
        P_WRDATA,
        P_RD
    } phase_t;

    phase_t     ph;
    logic       scl_f, sda_f, scl_p, sda_p;
    logic [3:0] cnt;
    logic [7:0] shift;
    logic [7:0] txd;
    logic [7:0] ptr;
    logic       nack;

    i2c_glitch_filter u_fscl (.clk(clk), .rst(rst), .raw(scl),   .filt(scl_f));
    i2c_glitch_filter u_fsda (.clk(clk), .rst(rst), .raw(sda_i), .filt(sda_f));

    logic start, stop, rise, fall;
    assign start = sda_p & ~sda_f & scl_f & scl_p;
    assign stop  = ~sda_p & sda_f & scl_f & scl_p;
    assign rise  = scl_f & ~scl_p;
    assign fall  = ~scl_f & scl_p;

    logic [7:0] rd_data;
    always_comb begin
        case (ptr)
            8'd0:    rd_data = reg0_o;
            8'd1:    rd_data = reg1_o;
            8'd2:    rd_data = reg2_o;
            8'd3:    rd_data = reg3_o;
            8'd4:    rd_data = reg4_i;
            8'd5:    rd_data = reg5_i;
            8'd6:    rd_data = reg6_i;
            8'd7:    rd_data = reg7_i;
            default: rd_data = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            ph     <= P_IGN;
            scl_p  <= 1'b1;
            sda_p  <= 1'b1;
            cnt    <= 4'd0;
            shift  <= 8'h00;
            txd    <= 8'h00;
            ptr    <= 8'h00;
            nack   <= 1'b0;
            sda_o  <= 1'b1;
            reg0_o <= 8'h00;
            reg1_o <= 8'h00;
            reg2_o <= 8'h00;
            reg3_o <= 8'h00;
        end else begin
            scl_p <= scl_f;
            sda_p <= sda_f;
            if (stop) begin
                ph    <= P_IGN;
                sda_o <= 1'b1;
                cnt   <= 4'd0;
            end else if (start) begin
                ph    <= P_ADDR;
                sda_o <= 1'b1;
                cnt   <= 4'd0;
            end else if (rise) begin
                if (ph != P_IGN && cnt < 4'd9)
                    cnt <= cnt + 4'd1;
                if ((ph == P_ADDR || ph == P_WRPTR || ph == P_WRDATA) && cnt < 4'd8)
                    shift <= {shift[6:0], sda_f};
                if (ph == P_RD && cnt == 4'd8)
                    nack <= sda_f;
            end else if (fall) begin
                case (ph)
                    P_ADDR: begin
                        if (cnt == 4'd8) begin
                            if (shift[7:1] == 7'h3C) begin
                                sda_o <= 1'b0;
                            end else begin
                                ph    <= P_IGN;
                                sda_o <= 1'b1;
                            end
                        end else if (cnt == 4'd9) begin
                            cnt <= 4'd0;
                            if (shift[0]) begin
                                ph    <= P_RD;
                                txd   <= rd_data;
                                ptr   <= ptr + 8'd1;
                                sda_o <= rd_data[7];
                            end else begin
                                ph    <= P_WRPTR;
                                sda_o <= 1'b1;
                            end
                        end
                    end
                    P_WRPTR, P_WRDATA: begin
                        if (cnt == 4'd8) begin
                            sda_o <= 1'b0;
                            if (ph == P_WRPTR) begin
                                ptr <= shift;
                                ph  <= P_WRDATA;
                            end else begin
                                ptr <= ptr + 8'd1;
                                case (ptr)
                                    8'd0: reg0_o <= shift;
                                    8'd1: reg1_o <= shift;
                                    8'd2: reg2_o <= shift;
                                    8'd3: reg3_o <= shift;
                                    default: ;
                                endcase
                            end
                        end else if (cnt == 4'd9) begin
                            sda_o <= 1'b1;
                            cnt   <= 4'd0;
                        end
                    end
                    P_RD: begin
                        if (cnt >= 4'd1 && cnt <= 4'd7) begin
                            sda_o <= txd[3'd7 - cnt[2:0]];
                        end else if (cnt == 4'd8) begin
                            sda_o <= 1'b1;
                        end else if (cnt == 4'd9) begin
                            cnt <= 4'd0;
                            if (nack) begin
                                ph    <= P_IGN;
                                sda_o <= 1'b1;
                            end else begin
                                txd   <= rd_data;
                                ptr   <= ptr + 8'd1;
                                sda_o <= rd_data[7];
                            end
                        end
                    end
                    default: begin
                        sda_o <= 1'b1;
                    end
                endcase
            end
        end
    end

endmodule
