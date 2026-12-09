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
        S_IDLE,     // not addressed, waiting for START
        S_ADDR,     // receiving address byte
        S_ADDR_ACK, // acknowledge phase of address byte
        S_WRX,      // receiving a write-transfer byte
        S_WACK,     // acknowledge phase of write-transfer byte
        S_RTX,      // transmitting a read-transfer byte
        S_RACK      // master acknowledge phase of read-transfer byte
    } state_t;

    state_t state;

    logic scl_f, sda_f;   // glitch-filtered inputs
    logic scl_p, sda_p;   // previous filtered values
    logic [3:0] cnt;      // bit counter (counts scl rising edges)
    logic [7:0] sh;       // shift register
    logic [7:0] txb;      // byte being transmitted
    logic [7:0] ptr;      // register pointer
    logic [7:0] rdata;    // register selected by pointer (read value)
    logic       first;    // first byte of write transfer (pointer byte)
    logic       rd_dir;   // direction of current transfer (1 = read)

    logic scl_rise, scl_fall, sda_fall, sda_rise, start_c, stop_c;

    i2c_glitch_filter u_scl_filt (
        .clk   (clk),
        .rst   (rst),
        .d_in  (scl),
        .d_out (scl_f)
    );

    i2c_glitch_filter u_sda_filt (
        .clk   (clk),
        .rst   (rst),
        .d_in  (sda_i),
        .d_out (sda_f)
    );

    always_comb begin
        scl_rise = scl_f & ~scl_p;
        scl_fall = ~scl_f & scl_p;
        sda_fall = ~sda_f & sda_p;
        sda_rise = sda_f & ~sda_p;
        start_c  = sda_fall & scl_f;
        stop_c   = sda_rise & scl_f;
    end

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
        scl_p <= scl_f;
        sda_p <= sda_f;

        if (rst) begin
            state  <= S_IDLE;
            sda_o  <= 1'b1;
            reg0_o <= 8'h00;
            reg1_o <= 8'h00;
            reg2_o <= 8'h00;
            reg3_o <= 8'h00;
            ptr    <= 8'h00;
            cnt    <= 4'd0;
            sh     <= 8'h00;
            txb    <= 8'h00;
            first  <= 1'b0;
            rd_dir <= 1'b0;
        end else if (start_c) begin
            state <= S_ADDR;
            cnt   <= 4'd0;
            sh    <= 8'h00;
            sda_o <= 1'b1;
        end else if (stop_c) begin
            state <= S_IDLE;
            sda_o <= 1'b1;
        end else begin
            case (state)
                S_IDLE: begin
                    sda_o <= 1'b1;
                end

                S_ADDR: begin
                    if (scl_rise) begin
                        sh  <= {sh[6:0], sda_f};
                        cnt <= cnt + 4'd1;
                    end else if (scl_fall && cnt == 4'd8) begin
                        if (sh[7:1] == 7'h3C) begin
                            sda_o  <= 1'b0;
                            rd_dir <= sh[0];
                            state  <= S_ADDR_ACK;
                        end else begin
                            sda_o <= 1'b1;
                            state <= S_IDLE;
                        end
                    end
                end

                S_ADDR_ACK: begin
                    if (scl_fall) begin
                        cnt <= 4'd0;
                        if (rd_dir) begin
                            txb   <= rdata;
                            sda_o <= rdata[7];
                            state <= S_RTX;
                        end else begin
                            first <= 1'b1;
                            sh    <= 8'h00;
                            sda_o <= 1'b1;
                            state <= S_WRX;
                        end
                    end
                end

                S_WRX: begin
                    if (scl_rise) begin
                        sh  <= {sh[6:0], sda_f};
                        cnt <= cnt + 4'd1;
                    end else if (scl_fall && cnt == 4'd8) begin
                        sda_o <= 1'b0;
                        state <= S_WACK;
                        if (first) begin
                            ptr   <= sh;
                            first <= 1'b0;
                        end else begin
                            ptr <= ptr + 8'd1;
                            case (ptr)
                                8'd0: reg0_o <= sh;
                                8'd1: reg1_o <= sh;
                                8'd2: reg2_o <= sh;
                                8'd3: reg3_o <= sh;
                                default: ;
                            endcase
                        end
                    end
                end

                S_WACK: begin
                    if (scl_fall) begin
                        sda_o <= 1'b1;
                        cnt   <= 4'd0;
                        state <= S_WRX;
                    end
                end

                S_RTX: begin
                    if (scl_rise) begin
                        cnt <= cnt + 4'd1;
                    end else if (scl_fall) begin
                        if (cnt == 4'd8) begin
                            sda_o <= 1'b1;
                            ptr   <= ptr + 8'd1;
                            state <= S_RACK;
                        end else begin
                            sda_o <= txb[~cnt[2:0]];
                        end
                    end
                end

                S_RACK: begin
                    if (scl_rise) begin
                        if (sda_f) begin
                            // master did not acknowledge: stop sending
                            state <= S_IDLE;
                        end
                    end else if (scl_fall) begin
                        txb   <= rdata;
                        sda_o <= rdata[7];
                        cnt   <= 4'd0;
                        state <= S_RTX;
                    end
                end

                default: begin
                    state <= S_IDLE;
                    sda_o <= 1'b1;
                end
            endcase
        end
    end

endmodule

module i2c_glitch_filter (
    input  logic clk,
    input  logic rst,
    input  logic d_in,
    output logic d_out
);
    logic       s1, s2;
    logic [2:0] cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            s1    <= 1'b1;
            s2    <= 1'b1;
            cnt   <= 3'd0;
            d_out <= 1'b1;
        end else begin
            s1 <= d_in;
            s2 <= s1;
            if (s2 != d_out) begin
                if (cnt == 3'd4) begin
                    d_out <= s2;
                    cnt   <= 3'd0;
                end else begin
                    cnt <= cnt + 3'd1;
                end
            end else begin
                cnt <= 3'd0;
            end
        end
    end
endmodule
