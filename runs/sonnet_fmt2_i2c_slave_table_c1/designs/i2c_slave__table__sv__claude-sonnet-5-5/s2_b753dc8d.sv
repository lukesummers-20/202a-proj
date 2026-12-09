module i2c_filt (
    input  logic clk,
    input  logic rst,
    input  logic din,
    output logic dout
);
    logic       s1, s2;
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
            end else if (cnt == 3'd5) begin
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

    typedef enum logic [2:0] {IDLE, ADDR, WPTR, WDATA, RDATA} state_t;

    state_t     state;
    logic       scl_f, sda_f;
    logic       scl_p, sda_p;
    logic [3:0] cnt;
    logic [7:0] rxsh;
    logic [7:0] txbyte;
    logic [7:0] ptr;
    logic       is_read;
    logic       m_ack;
    logic [7:0] regs [4];
    logic [7:0] rdval;

    i2c_filt u_fs (.clk(clk), .rst(rst), .din(scl),   .dout(scl_f));
    i2c_filt u_fd (.clk(clk), .rst(rst), .din(sda_i), .dout(sda_f));

    assign reg0_o = regs[0];
    assign reg1_o = regs[1];
    assign reg2_o = regs[2];
    assign reg3_o = regs[3];

    always_comb begin
        case (ptr)
            8'd0:    rdval = regs[0];
            8'd1:    rdval = regs[1];
            8'd2:    rdval = regs[2];
            8'd3:    rdval = regs[3];
            8'd4:    rdval = reg4_i;
            8'd5:    rdval = reg5_i;
            8'd6:    rdval = reg6_i;
            8'd7:    rdval = reg7_i;
            default: rdval = 8'h00;
        endcase
    end

    logic scl_rise, scl_fall, start_c, stop_c;
    assign scl_rise = scl_f & ~scl_p;
    assign scl_fall = ~scl_f & scl_p;
    assign start_c  = scl_f & ~sda_f & sda_p;
    assign stop_c   = scl_f & sda_f & ~sda_p;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_p   <= scl;
            sda_p   <= sda_i;
            state   <= IDLE;
            sda_o   <= 1'b1;
            cnt     <= 4'd0;
            rxsh    <= 8'd0;
            txbyte  <= 8'd0;
            ptr     <= 8'd0;
            is_read <= 1'b0;
            m_ack   <= 1'b0;
            regs[0] <= 8'd0;
            regs[1] <= 8'd0;
            regs[2] <= 8'd0;
            regs[3] <= 8'd0;
        end else begin
            scl_p <= scl_f;
            sda_p <= sda_f;

            if (start_c) begin
                state <= ADDR;
                cnt   <= 4'd0;
            end else if (stop_c) begin
                state <= IDLE;
            end else if (scl_rise) begin
                if (state == ADDR || state == WPTR || state == WDATA) begin
                    if (cnt < 4'd8) begin
                        rxsh <= {rxsh[6:0], sda_f};
                        cnt  <= cnt + 4'd1;
                    end else if (cnt == 4'd8) begin
                        cnt <= 4'd9;
                    end
                end else if (state == RDATA) begin
                    if (cnt < 4'd8) begin
                        cnt <= cnt + 4'd1;
                    end else if (cnt == 4'd8) begin
                        m_ack <= ~sda_f;
                        cnt   <= 4'd9;
                    end
                end
            end else if (scl_fall) begin
                case (state)
                    ADDR: begin
                        if (cnt == 4'd8) begin
                            if (rxsh[7:1] == 7'h3C) begin
                                sda_o   <= 1'b0;
                                is_read <= rxsh[0];
                            end else begin
                                sda_o <= 1'b1;
                                state <= IDLE;
                            end
                        end else if (cnt == 4'd9) begin
                            cnt <= 4'd0;
                            if (is_read) begin
                                state  <= RDATA;
                                txbyte <= rdval;
                                sda_o  <= rdval[7];
                                ptr    <= ptr + 8'd1;
                            end else begin
                                state <= WPTR;
                                sda_o <= 1'b1;
                            end
                        end else begin
                            sda_o <= 1'b1;
                        end
                    end
                    WPTR: begin
                        if (cnt == 4'd8) begin
                            ptr   <= rxsh;
                            sda_o <= 1'b0;
                        end else if (cnt == 4'd9) begin
                            sda_o <= 1'b1;
                            state <= WDATA;
                            cnt   <= 4'd0;
                        end else begin
                            sda_o <= 1'b1;
                        end
                    end
                    WDATA: begin
                        if (cnt == 4'd8) begin
                            if (ptr < 8'd4) regs[ptr[1:0]] <= rxsh;
                            ptr   <= ptr + 8'd1;
                            sda_o <= 1'b0;
                        end else if (cnt == 4'd9) begin
                            sda_o <= 1'b1;
                            cnt   <= 4'd0;
                        end else begin
                            sda_o <= 1'b1;
                        end
                    end
                    RDATA: begin
                        if (cnt == 4'd8) begin
                            sda_o <= 1'b1;
                        end else if (cnt == 4'd9) begin
                            if (m_ack) begin
                                txbyte <= rdval;
                                sda_o  <= rdval[7];
                                ptr    <= ptr + 8'd1;
                                cnt    <= 4'd0;
                            end else begin
                                sda_o <= 1'b1;
                                state <= IDLE;
                            end
                        end else if (cnt != 4'd0) begin
                            sda_o <= txbyte[~cnt[2:0]];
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
