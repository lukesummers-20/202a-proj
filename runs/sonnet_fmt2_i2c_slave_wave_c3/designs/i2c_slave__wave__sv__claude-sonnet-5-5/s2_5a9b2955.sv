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

    typedef enum logic [1:0] {
        ST_IGN  = 2'd0,
        ST_ADDR = 2'd1,
        ST_WR   = 2'd2,
        ST_RD   = 2'd3
    } state_t;

    state_t state;

    // synchronizers and glitch filters
    logic [1:0] scl_s, sda_s;
    logic [4:0] scl_h, sda_h;
    logic       scl_f, sda_f, scl_d, sda_d;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s <= 2'b11;
            sda_s <= 2'b11;
            scl_h <= 5'b11111;
            sda_h <= 5'b11111;
            scl_f <= 1'b1;
            sda_f <= 1'b1;
            scl_d <= 1'b1;
            sda_d <= 1'b1;
        end else begin
            scl_s <= {scl_s[0], scl};
            sda_s <= {sda_s[0], sda_i};
            scl_h <= {scl_h[3:0], scl_s[1]};
            sda_h <= {sda_h[3:0], sda_s[1]};
            if (scl_h == 5'b11111)      scl_f <= 1'b1;
            else if (scl_h == 5'b00000) scl_f <= 1'b0;
            if (sda_h == 5'b11111)      sda_f <= 1'b1;
            else if (sda_h == 5'b00000) sda_f <= 1'b0;
            scl_d <= scl_f;
            sda_d <= sda_f;
        end
    end

    logic scl_rise, scl_fall, start_c, stop_c;
    assign scl_rise = scl_f & ~scl_d;
    assign scl_fall = ~scl_f & scl_d;
    assign start_c  = scl_f & scl_d & ~sda_f & sda_d;
    assign stop_c   = scl_f & scl_d & sda_f & ~sda_d;

    logic [7:0] ptr;
    logic [7:0] shreg;
    logic [7:0] txd;
    logic [3:0] cnt;
    logic       addr_rw;
    logic       first;
    logic       ack_m;

    logic [7:0] rdata;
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
            state   <= ST_IGN;
            sda_o   <= 1'b1;
            cnt     <= 4'd0;
            ptr     <= 8'd0;
            shreg   <= 8'd0;
            txd     <= 8'd0;
            addr_rw <= 1'b0;
            first   <= 1'b0;
            ack_m   <= 1'b0;
            reg0_o  <= 8'd0;
            reg1_o  <= 8'd0;
            reg2_o  <= 8'd0;
            reg3_o  <= 8'd0;
        end else begin
            if (start_c) begin
                state <= ST_ADDR;
                cnt   <= 4'd0;
                sda_o <= 1'b1;
            end else if (stop_c) begin
                state <= ST_IGN;
                cnt   <= 4'd0;
                sda_o <= 1'b1;
            end else if (scl_rise) begin
                cnt <= cnt + 4'd1;
                if ((state == ST_ADDR || state == ST_WR) && cnt < 4'd8)
                    shreg <= {shreg[6:0], sda_f};
                if (state == ST_RD && cnt == 4'd8)
                    ack_m <= ~sda_f;
            end else if (scl_fall) begin
                case (state)
                    ST_ADDR: begin
                        if (cnt == 4'd8) begin
                            if (shreg[7:1] == 7'h3C) begin
                                sda_o   <= 1'b0;
                                addr_rw <= shreg[0];
                            end else begin
                                state <= ST_IGN;
                                sda_o <= 1'b1;
                            end
                        end else if (cnt == 4'd9) begin
                            cnt <= 4'd0;
                            if (addr_rw) begin
                                state <= ST_RD;
                                txd   <= rdata;
                                sda_o <= rdata[7];
                            end else begin
                                state <= ST_WR;
                                first <= 1'b1;
                                sda_o <= 1'b1;
                            end
                        end
                    end
                    ST_WR: begin
                        if (cnt == 4'd8) begin
                            sda_o <= 1'b0;
                            if (first) begin
                                ptr   <= shreg;
                                first <= 1'b0;
                            end else begin
                                ptr <= ptr + 8'd1;
                                case (ptr)
                                    8'd0:    reg0_o <= shreg;
                                    8'd1:    reg1_o <= shreg;
                                    8'd2:    reg2_o <= shreg;
                                    8'd3:    reg3_o <= shreg;
                                    default: ;
                                endcase
                            end
                        end else if (cnt == 4'd9) begin
                            sda_o <= 1'b1;
                            cnt   <= 4'd0;
                        end
                    end
                    ST_RD: begin
                        if (cnt >= 4'd1 && cnt <= 4'd7) begin
                            sda_o <= txd[~cnt[2:0]];
                        end else if (cnt == 4'd8) begin
                            sda_o <= 1'b1;
                            ptr   <= ptr + 8'd1;
                        end else if (cnt == 4'd9) begin
                            cnt <= 4'd0;
                            if (ack_m) begin
                                txd   <= rdata;
                                sda_o <= rdata[7];
                            end else begin
                                state <= ST_IGN;
                                sda_o <= 1'b1;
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
