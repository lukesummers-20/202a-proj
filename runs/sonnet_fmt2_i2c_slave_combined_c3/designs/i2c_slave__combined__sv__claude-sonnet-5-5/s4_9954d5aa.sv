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

    // ------------------------------------------------------------
    // Glitch filter: synchronize, then require 5 consecutive equal
    // samples before the filtered level changes.
    // ------------------------------------------------------------
    logic scl_f, sda_f;
    logic scl_p, sda_p;

    i2c_glitch_filter u_fscl (.clk(clk), .rst(rst), .d(scl),   .q(scl_f));
    i2c_glitch_filter u_fsda (.clk(clk), .rst(rst), .d(sda_i), .q(sda_f));

    logic scl_rise, scl_fall, start_c, stop_c;
    assign scl_rise = scl_f & ~scl_p;
    assign scl_fall = ~scl_f & scl_p;
    assign start_c  = scl_f & sda_p & ~sda_f;
    assign stop_c   = scl_f & ~sda_p & sda_f;

    // ------------------------------------------------------------
    // Core
    // ------------------------------------------------------------
    typedef enum logic [2:0] {IDLE, ADDR, WPTR, WDATA, RDATA, RACK, RLOAD} st_t;

    st_t        st;
    logic [3:0] bitcnt;
    logic [7:0] shift;
    logic [7:0] tx;
    logic [7:0] ptr;
    logic       dir;
    logic [7:0] r0, r1, r2, r3;

    assign reg0_o = r0;
    assign reg1_o = r1;
    assign reg2_o = r2;
    assign reg3_o = r3;

    logic [7:0] rdval;
    always_comb begin
        case (ptr)
            8'd0:    rdval = r0;
            8'd1:    rdval = r1;
            8'd2:    rdval = r2;
            8'd3:    rdval = r3;
            8'd4:    rdval = reg4_i;
            8'd5:    rdval = reg5_i;
            8'd6:    rdval = reg6_i;
            8'd7:    rdval = reg7_i;
            default: rdval = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_p  <= 1'b1;
            sda_p  <= 1'b1;
            st     <= IDLE;
            bitcnt <= 4'd0;
            shift  <= 8'h00;
            tx     <= 8'h00;
            ptr    <= 8'h00;
            dir    <= 1'b0;
            sda_o  <= 1'b1;
            r0     <= 8'h00;
            r1     <= 8'h00;
            r2     <= 8'h00;
            r3     <= 8'h00;
        end else begin
            scl_p <= scl_f;
            sda_p <= sda_f;

            if (start_c) begin
                st     <= ADDR;
                bitcnt <= 4'd0;
                sda_o  <= 1'b1;
            end else if (stop_c) begin
                st     <= IDLE;
                bitcnt <= 4'd0;
                sda_o  <= 1'b1;
            end else if (scl_rise) begin
                case (st)
                    ADDR, WPTR, WDATA: begin
                        if (bitcnt < 4'd8) begin
                            shift  <= {shift[6:0], sda_f};
                            bitcnt <= bitcnt + 4'd1;
                        end
                    end
                    RDATA: begin
                        if (bitcnt < 4'd8) bitcnt <= bitcnt + 4'd1;
                    end
                    RACK: begin
                        st <= sda_f ? IDLE : RLOAD;
                    end
                    default: ;
                endcase
            end else if (scl_fall) begin
                case (st)
                    ADDR, WPTR, WDATA: begin
                        if (bitcnt == 4'd8) begin
                            case (st)
                                ADDR: begin
                                    if (shift[7:1] == 7'h3C) begin
                                        sda_o  <= 1'b0;
                                        dir    <= shift[0];
                                        bitcnt <= 4'd9;
                                    end else begin
                                        st     <= IDLE;
                                        bitcnt <= 4'd0;
                                        sda_o  <= 1'b1;
                                    end
                                end
                                WPTR: begin
                                    ptr    <= shift;
                                    sda_o  <= 1'b0;
                                    bitcnt <= 4'd9;
                                end
                                default: begin // WDATA
                                    case (ptr)
                                        8'd0: r0 <= shift;
                                        8'd1: r1 <= shift;
                                        8'd2: r2 <= shift;
                                        8'd3: r3 <= shift;
                                        default: ;
                                    endcase
                                    ptr    <= ptr + 8'd1;
                                    sda_o  <= 1'b0;
                                    bitcnt <= 4'd9;
                                end
                            endcase
                        end else if (bitcnt == 4'd9) begin
                            bitcnt <= 4'd0;
                            if (st == ADDR) begin
                                if (dir) begin
                                    st    <= RDATA;
                                    tx    <= rdval;
                                    sda_o <= rdval[7];
                                    ptr   <= ptr + 8'd1;
                                end else begin
                                    st    <= WPTR;
                                    sda_o <= 1'b1;
                                end
                            end else if (st == WPTR) begin
                                st    <= WDATA;
                                sda_o <= 1'b1;
                            end else begin
                                sda_o <= 1'b1;
                            end
                        end
                    end
                    RDATA: begin
                        if (bitcnt >= 4'd1 && bitcnt < 4'd8) begin
                            sda_o <= tx[~bitcnt[2:0]];
                        end else if (bitcnt == 4'd8) begin
                            sda_o  <= 1'b1;
                            st     <= RACK;
                            bitcnt <= 4'd0;
                        end
                    end
                    RLOAD: begin
                        st     <= RDATA;
                        bitcnt <= 4'd0;
                        tx     <= rdval;
                        sda_o  <= rdval[7];
                        ptr    <= ptr + 8'd1;
                    end
                    default: ;
                endcase
            end
        end
    end

endmodule

module i2c_glitch_filter (
    input  logic clk,
    input  logic rst,
    input  logic d,
    output logic q
);
    logic       s1, s2;
    logic [3:0] h;

    always_ff @(posedge clk) begin
        if (rst) begin
            s1 <= 1'b1;
            s2 <= 1'b1;
            h  <= 4'hF;
            q  <= 1'b1;
        end else begin
            s1 <= d;
            s2 <= s1;
            h  <= {h[2:0], s2};
            if (&{h, s2})
                q <= 1'b1;
            else if (~|{h, s2})
                q <= 1'b0;
        end
    end
endmodule
