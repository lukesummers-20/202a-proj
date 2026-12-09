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

    typedef enum logic [2:0] {IGN, ADDR, PTR, WR, RD} st_t;
    st_t state;

    // synchronizers and glitch filters
    logic scl_s1, scl_s2, sda_s1, sda_s2;
    logic scl_f, sda_f, scl_p, sda_p;
    logic [2:0] scl_c, sda_c;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s1 <= 1'b1; scl_s2 <= 1'b1;
            sda_s1 <= 1'b1; sda_s2 <= 1'b1;
            scl_f <= 1'b1; sda_f <= 1'b1;
            scl_p <= 1'b1; sda_p <= 1'b1;
            scl_c <= 3'd0; sda_c <= 3'd0;
        end else begin
            scl_s1 <= scl;   scl_s2 <= scl_s1;
            sda_s1 <= sda_i; sda_s2 <= sda_s1;
            scl_p <= scl_f;
            sda_p <= sda_f;
            if (scl_s2 != scl_f) begin
                if (scl_c == 3'd4) begin
                    scl_f <= scl_s2;
                    scl_c <= 3'd0;
                end else begin
                    scl_c <= scl_c + 3'd1;
                end
            end else begin
                scl_c <= 3'd0;
            end
            if (sda_s2 != sda_f) begin
                if (sda_c == 3'd4) begin
                    sda_f <= sda_s2;
                    sda_c <= 3'd0;
                end else begin
                    sda_c <= sda_c + 3'd1;
                end
            end else begin
                sda_c <= 3'd0;
            end
        end
    end

    logic scl_rise, scl_fall, start_c, stop_c;
    always_comb begin
        scl_rise = scl_f & ~scl_p;
        scl_fall = ~scl_f & scl_p;
        start_c  = scl_f & sda_p & ~sda_f;
        stop_c   = scl_f & ~sda_p & sda_f;
    end

    logic [7:0] ptr;
    logic [7:0] sh;
    logic [7:0] tx;
    logic [3:0] cnt;
    logic       rw;
    logic       mack;

    logic [7:0] rdata;
    always_comb begin
        case (ptr)
            8'd0: rdata = reg0_o;
            8'd1: rdata = reg1_o;
            8'd2: rdata = reg2_o;
            8'd3: rdata = reg3_o;
            8'd4: rdata = reg4_i;
            8'd5: rdata = reg5_i;
            8'd6: rdata = reg6_i;
            8'd7: rdata = reg7_i;
            default: rdata = 8'h00;
        endcase
    end

    logic [7:0] newbyte;
    always_comb newbyte = {sh[6:0], sda_f};

    always_ff @(posedge clk) begin
        if (rst) begin
            state  <= IGN;
            sda_o  <= 1'b1;
            cnt    <= 4'd0;
            ptr    <= 8'd0;
            sh     <= 8'd0;
            tx     <= 8'd0;
            rw     <= 1'b0;
            mack   <= 1'b0;
            reg0_o <= 8'd0;
            reg1_o <= 8'd0;
            reg2_o <= 8'd0;
            reg3_o <= 8'd0;
        end else begin
            if (start_c) begin
                state <= ADDR;
                cnt   <= 4'd0;
                sda_o <= 1'b1;
            end else if (stop_c) begin
                state <= IGN;
                cnt   <= 4'd0;
                sda_o <= 1'b1;
            end else begin
                case (state)
                    ADDR, PTR, WR: begin
                        if (scl_rise) begin
                            if (cnt < 4'd8) begin
                                sh  <= newbyte;
                                cnt <= cnt + 4'd1;
                                if (cnt == 4'd7) begin
                                    case (state)
                                        ADDR: begin
                                            if (newbyte[7:1] == 7'h3C)
                                                rw <= newbyte[0];
                                            else
                                                state <= IGN;
                                        end
                                        PTR: ptr <= newbyte;
                                        default: begin
                                            ptr <= ptr + 8'd1;
                                            case (ptr)
                                                8'd0: reg0_o <= newbyte;
                                                8'd1: reg1_o <= newbyte;
                                                8'd2: reg2_o <= newbyte;
                                                8'd3: reg3_o <= newbyte;
                                                default: ;
                                            endcase
                                        end
                                    endcase
                                end
                            end else if (cnt == 4'd8) begin
                                cnt <= 4'd9;
                            end
                        end else if (scl_fall) begin
                            if (cnt == 4'd8) begin
                                sda_o <= 1'b0;
                            end else if (cnt == 4'd9) begin
                                sda_o <= 1'b1;
                                cnt   <= 4'd0;
                                case (state)
                                    ADDR: begin
                                        if (rw) begin
                                            state <= RD;
                                            tx    <= rdata;
                                            ptr   <= ptr + 8'd1;
                                            sda_o <= rdata[7];
                                        end else begin
                                            state <= PTR;
                                        end
                                    end
                                    PTR: state <= WR;
                                    default: state <= WR;
                                endcase
                            end
                        end
                    end
                    RD: begin
                        if (scl_rise) begin
                            if (cnt < 4'd8) begin
                                cnt <= cnt + 4'd1;
                            end else if (cnt == 4'd8) begin
                                mack <= ~sda_f;
                                cnt  <= 4'd9;
                            end
                        end else if (scl_fall) begin
                            if (cnt >= 4'd1 && cnt <= 4'd7) begin
                                sda_o <= tx[3'd7 - cnt[2:0]];
                            end else if (cnt == 4'd8) begin
                                sda_o <= 1'b1;
                            end else if (cnt == 4'd9) begin
                                cnt <= 4'd0;
                                if (mack) begin
                                    tx    <= rdata;
                                    ptr   <= ptr + 8'd1;
                                    sda_o <= rdata[7];
                                end else begin
                                    state <= IGN;
                                    sda_o <= 1'b1;
                                end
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
