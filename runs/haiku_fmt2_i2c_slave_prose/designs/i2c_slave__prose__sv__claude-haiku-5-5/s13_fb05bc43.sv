module i2c_deb (
    input  logic clk,
    input  logic rst,
    input  logic din,
    output logic dout
);
    logic       s1;
    logic       s2;
    logic [2:0] cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            s1   <= 1'b1;
            s2   <= 1'b1;
            dout <= 1'b1;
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

    typedef enum logic [1:0] {
        M_IGN   = 2'd0,   // ignoring the bus until next START
        M_ADDR  = 2'd1,   // receiving address byte
        M_WDATA = 2'd2,   // receiving data byte in a write transfer
        M_TX    = 2'd3    // transmitting data byte in a read transfer
    } mode_t;

    mode_t      mode;
    logic [3:0] cnt;       // 0..7 data bits, 8 = ack bit (first half), 9 = ack bit (second half)
    logic [7:0] shift;
    logic [7:0] ptr;
    logic [7:0] rd_val;
    logic [7:0] bv;
    logic       pend;      // next write-direction byte is the pointer byte
    logic       rw_q;      // direction bit of the address byte

    logic scl_d, sda_d;
    logic scl_q, sda_q;
    logic scl_rise, scl_fall, start_ev, stop_ev;

    i2c_deb u_deb_scl (.clk(clk), .rst(rst), .din(scl),   .dout(scl_d));
    i2c_deb u_deb_sda (.clk(clk), .rst(rst), .din(sda_i), .dout(sda_d));

    always_comb begin
        scl_rise = scl_d & ~scl_q;
        scl_fall = ~scl_d & scl_q;
        start_ev = ~sda_d & sda_q & scl_d;
        stop_ev  = sda_d & ~sda_q & scl_d;
        bv       = {shift[6:0], sda_d};
    end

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
        scl_q <= scl_d;
        sda_q <= sda_d;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            mode   <= M_IGN;
            cnt    <= 4'd0;
            shift  <= 8'h00;
            sda_o  <= 1'b1;
            ptr    <= 8'h00;
            pend   <= 1'b0;
            rw_q   <= 1'b0;
            reg0_o <= 8'h00;
            reg1_o <= 8'h00;
            reg2_o <= 8'h00;
            reg3_o <= 8'h00;
        end else if (start_ev) begin
            mode  <= M_ADDR;
            cnt   <= 4'd0;
            sda_o <= 1'b1;
        end else if (stop_ev) begin
            mode  <= M_IGN;
            sda_o <= 1'b1;
        end else if (scl_rise) begin
            case (mode)
                M_ADDR, M_WDATA: begin
                    if (cnt < 4'd7) begin
                        shift <= bv;
                        cnt   <= cnt + 4'd1;
                    end else if (cnt == 4'd7) begin
                        cnt <= 4'd8;
                        if (mode == M_ADDR) begin
                            if (bv[7:1] == 7'h3C) begin
                                rw_q <= bv[0];
                            end else begin
                                mode <= M_IGN;
                            end
                        end else begin
                            if (pend) begin
                                ptr  <= bv;
                                pend <= 1'b0;
                            end else begin
                                case (ptr)
                                    8'd0: reg0_o <= bv;
                                    8'd1: reg1_o <= bv;
                                    8'd2: reg2_o <= bv;
                                    8'd3: reg3_o <= bv;
                                    default: ;
                                endcase
                                ptr <= ptr + 8'd1;
                            end
                        end
                    end else if (cnt == 4'd8) begin
                        cnt <= 4'd9;
                    end
                end
                M_TX: begin
                    if (cnt < 4'd8) begin
                        shift <= {shift[6:0], 1'b0};
                        cnt   <= cnt + 4'd1;
                    end else if (cnt == 4'd8) begin
                        cnt <= 4'd9;
                        if (sda_d) begin
                            // master did not acknowledge: stop sending
                            mode <= M_IGN;
                        end
                    end
                end
                default: ;
            endcase
        end else if (scl_fall) begin
            case (mode)
                M_ADDR: begin
                    if (cnt == 4'd8) begin
                        sda_o <= 1'b0;  // acknowledge address
                    end else if (cnt == 4'd9) begin
                        sda_o <= 1'b1;
                        cnt   <= 4'd0;
                        if (rw_q) begin
                            mode  <= M_TX;
                            shift <= rd_val;
                            sda_o <= rd_val[7];
                            ptr   <= ptr + 8'd1;
                        end else begin
                            mode <= M_WDATA;
                            pend <= 1'b1;
                        end
                    end
                end
                M_WDATA: begin
                    if (cnt == 4'd8) begin
                        sda_o <= 1'b0;  // acknowledge data byte
                    end else if (cnt == 4'd9) begin
                        sda_o <= 1'b1;
                        cnt   <= 4'd0;
                    end
                end
                M_TX: begin
                    if (cnt < 4'd8) begin
                        sda_o <= shift[7];
                    end else if (cnt == 4'd8) begin
                        sda_o <= 1'b1;  // release for master ack/nack
                    end else if (cnt == 4'd9) begin
                        // master acknowledged: send next byte
                        cnt   <= 4'd0;
                        shift <= rd_val;
                        sda_o <= rd_val[7];
                        ptr   <= ptr + 8'd1;
                    end
                end
                default: ;
            endcase
        end
    end

endmodule
