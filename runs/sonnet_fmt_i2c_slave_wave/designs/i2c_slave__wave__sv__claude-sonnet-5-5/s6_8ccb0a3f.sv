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
        ST_IDLE,
        ST_ADDR,
        ST_ADDR_ACK,
        ST_WR,
        ST_RD
    } state_t;

    // ---------------- synchronizer + glitch filter ----------------
    logic scl_s1, scl_s2, sda_s1, sda_s2;
    logic scl_f, sda_f, scl_p, sda_p;
    logic [2:0] scl_cnt, sda_cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s1 <= 1'b1; scl_s2 <= 1'b1;
            sda_s1 <= 1'b1; sda_s2 <= 1'b1;
            scl_f  <= 1'b1; sda_f  <= 1'b1;
            scl_p  <= 1'b1; sda_p  <= 1'b1;
            scl_cnt <= 3'd0; sda_cnt <= 3'd0;
        end else begin
            scl_s1 <= scl;  scl_s2 <= scl_s1;
            sda_s1 <= sda_i; sda_s2 <= sda_s1;
            scl_p <= scl_f;
            sda_p <= sda_f;
            if (scl_s2 != scl_f) begin
                if (scl_cnt == 3'd4) begin
                    scl_f   <= scl_s2;
                    scl_cnt <= 3'd0;
                end else begin
                    scl_cnt <= scl_cnt + 3'd1;
                end
            end else begin
                scl_cnt <= 3'd0;
            end
            if (sda_s2 != sda_f) begin
                if (sda_cnt == 3'd4) begin
                    sda_f   <= sda_s2;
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
    assign scl_rise = scl_f & ~scl_p;
    assign scl_fall = ~scl_f & scl_p;
    assign start_c  = scl_f & sda_p & ~sda_f;
    assign stop_c   = scl_f & ~sda_p & sda_f;

    // ---------------- protocol engine ----------------
    state_t     state;
    logic [3:0] bitcnt;
    logic [7:0] sh, txd;
    logic [7:0] ptr;
    logic       ptr_next, rw, nack;

    logic [7:0] nb, rdata, txs;
    assign nb  = {sh[6:0], sda_f};
    assign txs = txd << bitcnt[2:0];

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
            state    <= ST_IDLE;
            bitcnt   <= 4'd0;
            sh       <= 8'd0;
            txd      <= 8'd0;
            ptr      <= 8'd0;
            ptr_next <= 1'b0;
            rw       <= 1'b0;
            nack     <= 1'b0;
            sda_o    <= 1'b1;
            reg0_o   <= 8'd0;
            reg1_o   <= 8'd0;
            reg2_o   <= 8'd0;
            reg3_o   <= 8'd0;
        end else if (start_c) begin
            state  <= ST_ADDR;
            bitcnt <= 4'd0;
            sda_o  <= 1'b1;
        end else if (stop_c) begin
            state  <= ST_IDLE;
            bitcnt <= 4'd0;
            sda_o  <= 1'b1;
        end else if (scl_rise) begin
            case (state)
                ST_ADDR: begin
                    sh <= nb;
                    bitcnt <= bitcnt + 4'd1;
                    if (bitcnt == 4'd7) begin
                        if (nb[7:1] == 7'h3C) begin
                            state <= ST_ADDR_ACK;
                            rw    <= nb[0];
                        end else begin
                            state <= ST_IDLE;
                        end
                    end
                end
                ST_ADDR_ACK: begin
                    if (bitcnt == 4'd8) bitcnt <= 4'd9;
                end
                ST_WR: begin
                    if (bitcnt < 4'd8) begin
                        sh <= nb;
                        bitcnt <= bitcnt + 4'd1;
                        if (bitcnt == 4'd7) begin
                            if (ptr_next) begin
                                ptr      <= nb;
                                ptr_next <= 1'b0;
                            end else begin
                                ptr <= ptr + 8'd1;
                                case (ptr)
                                    8'd0: reg0_o <= nb;
                                    8'd1: reg1_o <= nb;
                                    8'd2: reg2_o <= nb;
                                    8'd3: reg3_o <= nb;
                                    default: ;
                                endcase
                            end
                        end
                    end else if (bitcnt == 4'd8) begin
                        bitcnt <= 4'd9;
                    end
                end
                ST_RD: begin
                    if (bitcnt < 4'd7) begin
                        bitcnt <= bitcnt + 4'd1;
                    end else if (bitcnt == 4'd7) begin
                        bitcnt <= 4'd8;
                        ptr    <= ptr + 8'd1;
                    end else if (bitcnt == 4'd8) begin
                        nack   <= sda_f;
                        bitcnt <= 4'd9;
                    end
                end
                default: ;
            endcase
        end else if (scl_fall) begin
            case (state)
                ST_ADDR_ACK: begin
                    if (bitcnt == 4'd8) begin
                        sda_o <= 1'b0;
                    end else if (bitcnt == 4'd9) begin
                        bitcnt <= 4'd0;
                        if (rw) begin
                            state <= ST_RD;
                            txd   <= rdata;
                            sda_o <= rdata[7];
                        end else begin
                            state    <= ST_WR;
                            ptr_next <= 1'b1;
                            sda_o    <= 1'b1;
                        end
                    end
                end
                ST_WR: begin
                    if (bitcnt == 4'd8) begin
                        sda_o <= 1'b0;
                    end else if (bitcnt == 4'd9) begin
                        sda_o  <= 1'b1;
                        bitcnt <= 4'd0;
                    end
                end
                ST_RD: begin
                    if (bitcnt >= 4'd1 && bitcnt <= 4'd7) begin
                        sda_o <= txs[7];
                    end else if (bitcnt == 4'd8) begin
                        sda_o <= 1'b1;
                    end else if (bitcnt == 4'd9) begin
                        bitcnt <= 4'd0;
                        if (!nack) begin
                            txd   <= rdata;
                            sda_o <= rdata[7];
                        end else begin
                            state <= ST_IDLE;
                            sda_o <= 1'b1;
                        end
                    end
                end
                default: ;
            endcase
        end
    end

endmodule
