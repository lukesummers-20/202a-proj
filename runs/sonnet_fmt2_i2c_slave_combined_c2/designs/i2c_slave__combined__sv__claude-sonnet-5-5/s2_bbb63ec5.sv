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
        M_IDLE = 3'd0,
        M_ADDR = 3'd1,
        M_WR   = 3'd2,
        M_RDA  = 3'd3,
        M_RD   = 3'd4
    } mode_t;

    // ---------------- synchroniser + glitch filter ----------------
    logic scl_s1, scl_s2, sda_s1, sda_s2;
    logic scl_f, sda_f, scl_prev, sda_prev;
    logic [2:0] scl_cnt, sda_cnt;

    always_ff @(posedge clk) begin
        scl_s1 <= scl;
        scl_s2 <= scl_s1;
        sda_s1 <= sda_i;
        sda_s2 <= sda_s1;
        scl_prev <= scl_f;
        sda_prev <= sda_f;
        if (rst) begin
            scl_f   <= scl_s2;
            sda_f   <= sda_s2;
            scl_cnt <= 3'd0;
            sda_cnt <= 3'd0;
        end else begin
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

    logic start_c, stop_c, rise_c, fall_c;
    always_comb begin
        start_c = scl_f & sda_prev & ~sda_f;
        stop_c  = scl_f & ~sda_prev & sda_f;
        rise_c  = ~scl_prev & scl_f;
        fall_c  = scl_prev & ~scl_f;
    end

    // ---------------- protocol engine ----------------
    mode_t      mode;
    logic [3:0] cnt;
    logic [7:0] shift;
    logic [7:0] tx;
    logic [7:0] ptr;
    logic       ptr_pending;

    logic [7:0] rdval;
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
            mode        <= M_IDLE;
            cnt         <= 4'd0;
            sda_o       <= 1'b1;
            ptr_pending <= 1'b0;
        end else begin
            if (start_c) begin
                mode  <= M_ADDR;
                cnt   <= 4'd0;
                sda_o <= 1'b1;
            end else if (stop_c) begin
                mode  <= M_IDLE;
                sda_o <= 1'b1;
            end else if (rise_c && mode != M_IDLE) begin
                if (cnt < 4'd8) begin
                    shift <= {shift[6:0], sda_f};
                    cnt   <= cnt + 4'd1;
                end else if (cnt == 4'd8) begin
                    cnt <= 4'd9;
                    if (mode == M_RD && sda_f) mode <= M_IDLE;
                end
            end else if (fall_c && mode != M_IDLE) begin
                case (mode)
                    M_ADDR: begin
                        if (cnt == 4'd8) begin
                            if (shift[7:1] == 7'h3C) begin
                                sda_o <= 1'b0;
                                if (shift[0]) mode <= M_RDA;
                                else begin
                                    mode        <= M_WR;
                                    ptr_pending <= 1'b1;
                                end
                            end else begin
                                sda_o <= 1'b1;
                                mode  <= M_IDLE;
                            end
                        end
                    end
                    M_WR: begin
                        if (cnt == 4'd8) begin
                            sda_o <= 1'b0;
                            if (ptr_pending) begin
                                ptr         <= shift;
                                ptr_pending <= 1'b0;
                            end else begin
                                ptr <= ptr + 8'd1;
                                case (ptr)
                                    8'd0: reg0_o <= shift;
                                    8'd1: reg1_o <= shift;
                                    8'd2: reg2_o <= shift;
                                    8'd3: reg3_o <= shift;
                                    default: ;
                                endcase
                            end
                        end else if (cnt == 4'd9) begin
                            sda_o <= 1'b1;
                            cnt   <= 4'd0;
                        end
                    end
                    M_RDA: begin
                        if (cnt == 4'd9) begin
                            sda_o <= rdval[7];
                            tx    <= rdval;
                            ptr   <= ptr + 8'd1;
                            cnt   <= 4'd0;
                            mode  <= M_RD;
                        end
                    end
                    M_RD: begin
                        if (cnt >= 4'd1 && cnt <= 4'd7) begin
                            sda_o <= tx[~cnt[2:0]];
                        end else if (cnt == 4'd8) begin
                            sda_o <= 1'b1;
                        end else if (cnt == 4'd9) begin
                            sda_o <= rdval[7];
                            tx    <= rdval;
                            ptr   <= ptr + 8'd1;
                            cnt   <= 4'd0;
                        end
                    end
                    default: ;
                endcase
            end
        end
    end

endmodule
