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
        ST_IGNORE = 3'd0,
        ST_ADDR   = 3'd1,
        ST_RXD    = 3'd2,
        ST_ACK    = 3'd3,
        ST_TX     = 3'd4,
        ST_MACK   = 3'd5,
        ST_MNEXT  = 3'd6
    } state_t;

    state_t state;

    // synchronizers
    logic scl_s1, scl_s2, sda_s1, sda_s2;
    // filtered values
    logic sclf, sdaf, sclp, sdap;
    logic [2:0] scl_cnt, sda_cnt;

    always_ff @(posedge clk) begin
        scl_s1 <= scl;
        scl_s2 <= scl_s1;
        sda_s1 <= sda_i;
        sda_s2 <= sda_s1;

        sclp <= sclf;
        sdap <= sdaf;

        if (rst) begin
            sclf    <= scl_s2;
            sdaf    <= sda_s2;
            sclp    <= scl_s2;
            sdap    <= sda_s2;
            scl_cnt <= 3'd0;
            sda_cnt <= 3'd0;
        end else begin
            if (scl_s2 != sclf) begin
                if (scl_cnt == 3'd4) begin
                    sclf    <= scl_s2;
                    scl_cnt <= 3'd0;
                end else begin
                    scl_cnt <= scl_cnt + 3'd1;
                end
            end else begin
                scl_cnt <= 3'd0;
            end

            if (sda_s2 != sdaf) begin
                if (sda_cnt == 3'd4) begin
                    sdaf    <= sda_s2;
                    sda_cnt <= 3'd0;
                end else begin
                    sda_cnt <= sda_cnt + 3'd1;
                end
            end else begin
                sda_cnt <= 3'd0;
            end
        end
    end

    logic scl_rise, scl_fall, start_c, stop_c;
    assign scl_rise = sclf & ~sclp;
    assign scl_fall = ~sclf & sclp;
    assign start_c  = sclf & ~sdaf & sdap;
    assign stop_c   = sclf & sdaf & ~sdap;

    logic [7:0] regs [4];
    logic [7:0] ptr;
    logic [7:0] sh;
    logic [3:0] bitcnt;
    logic       is_read;
    logic       got_ptr;

    assign reg0_o = regs[0];
    assign reg1_o = regs[1];
    assign reg2_o = regs[2];
    assign reg3_o = regs[3];

    logic [7:0] rd_val;
    always_comb begin
        case (ptr)
            8'd0:    rd_val = regs[0];
            8'd1:    rd_val = regs[1];
            8'd2:    rd_val = regs[2];
            8'd3:    rd_val = regs[3];
            8'd4:    rd_val = reg4_i;
            8'd5:    rd_val = reg5_i;
            8'd6:    rd_val = reg6_i;
            8'd7:    rd_val = reg7_i;
            default: rd_val = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state   <= ST_IGNORE;
            sda_o   <= 1'b1;
            bitcnt  <= 4'd0;
            sh      <= 8'h00;
            is_read <= 1'b0;
            got_ptr <= 1'b0;
            ptr     <= 8'h00;
            regs[0] <= 8'h00;
            regs[1] <= 8'h00;
            regs[2] <= 8'h00;
            regs[3] <= 8'h00;
        end else if (start_c) begin
            state   <= ST_ADDR;
            sda_o   <= 1'b1;
            bitcnt  <= 4'd0;
            got_ptr <= 1'b0;
        end else if (stop_c) begin
            state   <= ST_IGNORE;
            sda_o   <= 1'b1;
        end else begin
            case (state)
                ST_ADDR, ST_RXD: begin
                    if (scl_rise && bitcnt < 4'd8) begin
                        sh     <= {sh[6:0], sdaf};
                        bitcnt <= bitcnt + 4'd1;
                    end else if (scl_fall && bitcnt == 4'd8) begin
                        if (state == ST_ADDR) begin
                            if (sh[7:1] == 7'h3C) begin
                                sda_o   <= 1'b0;
                                is_read <= sh[0];
                                got_ptr <= 1'b0;
                                state   <= ST_ACK;
                            end else begin
                                sda_o <= 1'b1;
                                state <= ST_IGNORE;
                            end
                        end else begin
                            sda_o <= 1'b0;
                            state <= ST_ACK;
                            if (!got_ptr) begin
                                ptr     <= sh;
                                got_ptr <= 1'b1;
                            end else begin
                                if (ptr < 8'd4) regs[ptr[1:0]] <= sh;
                                ptr <= ptr + 8'd1;
                            end
                        end
                    end
                end
                ST_ACK: begin
                    if (scl_fall) begin
                        if (is_read) begin
                            sda_o  <= rd_val[7];
                            sh     <= {rd_val[6:0], 1'b0};
                            bitcnt <= 4'd1;
                            ptr    <= ptr + 8'd1;
                            state  <= ST_TX;
                        end else begin
                            sda_o  <= 1'b1;
                            bitcnt <= 4'd0;
                            state  <= ST_RXD;
                        end
                    end
                end
                ST_TX: begin
                    if (scl_fall) begin
                        if (bitcnt == 4'd8) begin
                            sda_o <= 1'b1;
                            state <= ST_MACK;
                        end else begin
                            sda_o  <= sh[7];
                            sh     <= {sh[6:0], 1'b0};
                            bitcnt <= bitcnt + 4'd1;
                        end
                    end
                end
                ST_MACK: begin
                    if (scl_rise) begin
                        if (sdaf) state <= ST_IGNORE;
                        else      state <= ST_MNEXT;
                    end
                end
                ST_MNEXT: begin
                    if (scl_fall) begin
                        sda_o  <= rd_val[7];
                        sh     <= {rd_val[6:0], 1'b0};
                        bitcnt <= 4'd1;
                        ptr    <= ptr + 8'd1;
                        state  <= ST_TX;
                    end
                end
                default: begin
                    sda_o <= 1'b1;
                end
            endcase
        end
    end

endmodule
