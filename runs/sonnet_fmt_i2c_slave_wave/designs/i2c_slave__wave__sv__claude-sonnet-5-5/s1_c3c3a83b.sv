module i2c_glitch_filter (
    input  logic clk,
    input  logic rst,
    input  logic din,
    output logic dout
);
    logic       s1, s2;
    logic [2:0] fc;

    always_ff @(posedge clk) begin
        if (rst) begin
            s1   <= 1'b1;
            s2   <= 1'b1;
            fc   <= 3'd0;
            dout <= 1'b1;
        end else begin
            s1 <= din;
            s2 <= s1;
            if (s2 != dout) begin
                if (fc == 3'd4) begin
                    dout <= s2;
                    fc   <= 3'd0;
                end else begin
                    fc <= fc + 3'd1;
                end
            end else begin
                fc <= 3'd0;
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

    typedef enum logic [2:0] {IDLE, ADDR, WPTR, WDATA, RD} mode_t;

    logic scl_f, sda_f;
    logic scl_p, sda_p;

    i2c_glitch_filter u_fscl (.clk(clk), .rst(rst), .din(scl),   .dout(scl_f));
    i2c_glitch_filter u_fsda (.clk(clk), .rst(rst), .din(sda_i), .dout(sda_f));

    mode_t       mode;
    logic [3:0]  cnt;
    logic [7:0]  shreg;
    logic [7:0]  tx;
    logic [7:0]  ptr;
    logic        ack_pending;

    logic scl_rise, scl_fall, start_c, stop_c;
    assign scl_rise = scl_f & ~scl_p;
    assign scl_fall = ~scl_f & scl_p;
    assign start_c  = scl_f & sda_p & ~sda_f;
    assign stop_c   = scl_f & ~sda_p & sda_f;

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

    logic [7:0] rbyte;
    assign rbyte = {shreg[6:0], sda_f};

    logic [2:0] bidx;
    assign bidx = 3'd7 - cnt[2:0];

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_p       <= 1'b1;
            sda_p       <= 1'b1;
            mode        <= IDLE;
            cnt         <= 4'd0;
            shreg       <= 8'h00;
            tx          <= 8'h00;
            ptr         <= 8'h00;
            ack_pending <= 1'b0;
            sda_o       <= 1'b1;
            reg0_o      <= 8'h00;
            reg1_o      <= 8'h00;
            reg2_o      <= 8'h00;
            reg3_o      <= 8'h00;
        end else begin
            scl_p <= scl_f;
            sda_p <= sda_f;

            if (start_c) begin
                mode        <= ADDR;
                cnt         <= 4'd0;
                ack_pending <= 1'b0;
                sda_o       <= 1'b1;
            end else if (stop_c) begin
                mode        <= IDLE;
                cnt         <= 4'd0;
                ack_pending <= 1'b0;
                sda_o       <= 1'b1;
            end else if (scl_rise && mode != IDLE) begin
                if (cnt < 4'd8) begin
                    shreg <= rbyte;
                    cnt   <= cnt + 4'd1;
                    if (cnt == 4'd7) begin
                        case (mode)
                            ADDR: begin
                                if (rbyte[7:1] == 7'h3C) begin
                                    ack_pending <= 1'b1;
                                    mode        <= rbyte[0] ? RD : WPTR;
                                end else begin
                                    mode <= IDLE;
                                end
                            end
                            WPTR: begin
                                ptr         <= rbyte;
                                ack_pending <= 1'b1;
                                mode        <= WDATA;
                            end
                            WDATA: begin
                                case (ptr)
                                    8'd0: reg0_o <= rbyte;
                                    8'd1: reg1_o <= rbyte;
                                    8'd2: reg2_o <= rbyte;
                                    8'd3: reg3_o <= rbyte;
                                    default: ;
                                endcase
                                ptr         <= ptr + 8'd1;
                                ack_pending <= 1'b1;
                            end
                            RD: begin
                                ptr <= ptr + 8'd1;
                            end
                            default: ;
                        endcase
                    end
                end else if (cnt == 4'd8) begin
                    ack_pending <= 1'b0;
                    cnt         <= 4'd9;
                    if (mode == RD && !ack_pending && sda_f)
                        mode <= IDLE;
                end
            end else if (scl_fall && mode != IDLE) begin
                if (cnt == 4'd8) begin
                    sda_o <= ~ack_pending;
                end else if (cnt == 4'd9) begin
                    cnt   <= 4'd0;
                    sda_o <= 1'b1;
                    if (mode == RD) begin
                        tx    <= rd_val;
                        sda_o <= rd_val[7];
                    end
                end else if (cnt != 4'd0) begin
                    if (mode == RD)
                        sda_o <= tx[bidx];
                end
            end
        end
    end

endmodule
