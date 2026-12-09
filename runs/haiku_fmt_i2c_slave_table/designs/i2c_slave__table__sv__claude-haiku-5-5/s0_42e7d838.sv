module i2c_glitch_filter (
    input  logic clk,
    input  logic rst,
    input  logic d,
    output logic q
);
    logic       s1;
    logic       s2;
    logic [2:0] cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            s1  <= 1'b1;
            s2  <= 1'b1;
            q   <= 1'b1;
            cnt <= 3'd0;
        end else begin
            s1 <= d;
            s2 <= s1;
            if (s2 != q) begin
                if (cnt == 3'd4) begin
                    q   <= s2;
                    cnt <= 3'd0;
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

    localparam logic [6:0] DEV_ADDR = 7'h3C;

    typedef enum logic [3:0] {
        S_IDLE,
        S_RXA,       // receiving address byte
        S_RXA_DONE,  // address byte complete, decide ack on scl fall
        S_RXD,       // receiving data byte
        S_RXD_DONE,  // data byte complete, ack on scl fall
        S_ACK_HI,    // wait scl rise (ack pulse high)
        S_ACK_LO,    // wait scl fall (end of ack pulse)
        S_TX_LOAD,   // load next byte on scl fall
        S_TX_BIT,    // wait scl rise (master samples bit)
        S_TX_FALL,   // wait scl fall to drive next bit
        S_TX_END,    // wait scl fall to release after 8th bit
        S_TX_MA,     // wait scl rise, sample master ack
        S_IGN        // ignore bus until next START
    } state_t;

    state_t      st;
    logic [7:0]  sh;
    logic [7:0]  rxb;
    logic [2:0]  cnt;
    logic [7:0]  ptr;
    logic        rw;
    logic        got_ptr;

    logic scl_f, sda_f;
    logic scl_p, sda_p;
    logic scl_rise, scl_fall, start_c, stop_c;
    logic [7:0] rdval;

    i2c_glitch_filter u_scl_filt (.clk(clk), .rst(rst), .d(scl),   .q(scl_f));
    i2c_glitch_filter u_sda_filt (.clk(clk), .rst(rst), .d(sda_i), .q(sda_f));

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_p <= 1'b1;
            sda_p <= 1'b1;
        end else begin
            scl_p <= scl_f;
            sda_p <= sda_f;
        end
    end

    always_comb begin
        scl_rise = scl_f & ~scl_p;
        scl_fall = ~scl_f & scl_p;
        start_c  = sda_p & ~sda_f & scl_f;
        stop_c   = ~sda_p & sda_f & scl_f;
    end

    // Read value of the register currently selected by the pointer
    always_comb begin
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
            st      <= S_IDLE;
            sda_o   <= 1'b1;
            sh      <= 8'h00;
            rxb     <= 8'h00;
            cnt     <= 3'd0;
            ptr     <= 8'h00;
            rw      <= 1'b0;
            got_ptr <= 1'b0;
            reg0_o  <= 8'h00;
            reg1_o  <= 8'h00;
            reg2_o  <= 8'h00;
            reg3_o  <= 8'h00;
        end else if (start_c) begin
            st  <= S_RXA;
            cnt <= 3'd0;
        end else if (stop_c) begin
            st    <= S_IDLE;
            sda_o <= 1'b1;
        end else begin
            case (st)
                S_IDLE: begin
                    sda_o <= 1'b1;
                end

                S_IGN: begin
                    sda_o <= 1'b1;
                end

                S_RXA: begin
                    if (scl_rise) begin
                        sh <= {sh[6:0], sda_f};
                        if (cnt == 3'd7) begin
                            rxb <= {sh[6:0], sda_f};
                            st  <= S_RXA_DONE;
                        end else begin
                            cnt <= cnt + 3'd1;
                        end
                    end
                end

                S_RXA_DONE: begin
                    if (scl_fall) begin
                        if (rxb[7:1] == DEV_ADDR) begin
                            sda_o   <= 1'b0;
                            rw      <= rxb[0];
                            got_ptr <= 1'b0;
                            st      <= S_ACK_HI;
                        end else begin
                            sda_o <= 1'b1;
                            st    <= S_IGN;
                        end
                    end
                end

                S_RXD: begin
                    if (scl_rise) begin
                        sh <= {sh[6:0], sda_f};
                        if (cnt == 3'd7) begin
                            rxb <= {sh[6:0], sda_f};
                            st  <= S_RXD_DONE;
                        end else begin
                            cnt <= cnt + 3'd1;
                        end
                    end
                end

                S_RXD_DONE: begin
                    if (scl_fall) begin
                        sda_o <= 1'b0;
                        if (!got_ptr) begin
                            ptr     <= rxb;
                            got_ptr <= 1'b1;
                        end else begin
                            ptr <= ptr + 8'd1;
                            case (ptr)
                                8'd0: reg0_o <= rxb;
                                8'd1: reg1_o <= rxb;
                                8'd2: reg2_o <= rxb;
                                8'd3: reg3_o <= rxb;
                                default: ;
                            endcase
                        end
                        st <= S_ACK_HI;
                    end
                end

                S_ACK_HI: begin
                    if (scl_rise) begin
                        st <= S_ACK_LO;
                    end
                end

                S_ACK_LO: begin
                    if (scl_fall) begin
                        cnt <= 3'd0;
                        if (rw) begin
                            sda_o <= rdval[7];
                            sh    <= {rdval[6:0], 1'b0};
                            ptr   <= ptr + 8'd1;
                            st    <= S_TX_BIT;
                        end else begin
                            sda_o <= 1'b1;
                            st    <= S_RXD;
                        end
                    end
                end

                S_TX_BIT: begin
                    if (scl_rise) begin
                        if (cnt == 3'd7) begin
                            st <= S_TX_END;
                        end else begin
                            cnt <= cnt + 3'd1;
                            st  <= S_TX_FALL;
                        end
                    end
                end

                S_TX_FALL: begin
                    if (scl_fall) begin
                        sda_o <= sh[7];
                        sh    <= {sh[6:0], 1'b0};
                        st    <= S_TX_BIT;
                    end
                end

                S_TX_END: begin
                    if (scl_fall) begin
                        sda_o <= 1'b1;
                        st    <= S_TX_MA;
                    end
                end

                S_TX_MA: begin
                    if (scl_rise) begin
                        if (sda_f == 1'b0) begin
                            st <= S_TX_LOAD;
                        end else begin
                            st <= S_IGN;
                        end
                    end
                end

                S_TX_LOAD: begin
                    if (scl_fall) begin
                        sda_o <= rdval[7];
                        sh    <= {rdval[6:0], 1'b0};
                        ptr   <= ptr + 8'd1;
                        cnt   <= 3'd0;
                        st    <= S_TX_BIT;
                    end
                end

                default: begin
                    st <= S_IDLE;
                end
            endcase
        end
    end

endmodule
