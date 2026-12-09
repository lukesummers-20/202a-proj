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

    typedef enum logic [2:0] {IDLE, ADDR, WRP, WRD, RD} st_t;
    st_t state;

    // synchronizers and glitch filters
    logic scl_s1, scl_s2, scl_f, scl_p;
    logic sda_s1, sda_s2, sda_f, sda_p;
    logic [2:0] scl_cnt, sda_cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s1 <= 1'b1; scl_s2 <= 1'b1; scl_f <= 1'b1; scl_p <= 1'b1;
            sda_s1 <= 1'b1; sda_s2 <= 1'b1; sda_f <= 1'b1; sda_p <= 1'b1;
            scl_cnt <= 3'd0; sda_cnt <= 3'd0;
        end else begin
            scl_s1 <= scl;   scl_s2 <= scl_s1;
            sda_s1 <= sda_i; sda_s2 <= sda_s1;
            scl_p <= scl_f;
            sda_p <= sda_f;
            if (scl_s2 == scl_f) scl_cnt <= 3'd0;
            else if (scl_cnt == 3'd4) begin
                scl_f <= scl_s2;
                scl_cnt <= 3'd0;
            end else scl_cnt <= scl_cnt + 3'd1;
            if (sda_s2 == sda_f) sda_cnt <= 3'd0;
            else if (sda_cnt == 3'd4) begin
                sda_f <= sda_s2;
                sda_cnt <= 3'd0;
            end else sda_cnt <= sda_cnt + 3'd1;
        end
    end

    logic scl_rise, scl_fall, start_c, stop_c;
    assign scl_rise = scl_f & ~scl_p;
    assign scl_fall = ~scl_f & scl_p;
    assign start_c  = scl_f & scl_p & sda_p & ~sda_f;
    assign stop_c   = scl_f & scl_p & ~sda_p & sda_f;

    logic [7:0] regs0, regs1, regs2, regs3;
    logic [7:0] ptr, sh, tx;
    logic [3:0] pc;
    logic       rw;

    assign reg0_o = regs0;
    assign reg1_o = regs1;
    assign reg2_o = regs2;
    assign reg3_o = regs3;

    logic [7:0] rdval;
    always_comb begin
        case (ptr)
            8'd0:    rdval = regs0;
            8'd1:    rdval = regs1;
            8'd2:    rdval = regs2;
            8'd3:    rdval = regs3;
            8'd4:    rdval = reg4_i;
            8'd5:    rdval = reg5_i;
            8'd6:    rdval = reg6_i;
            8'd7:    rdval = reg7_i;
            default: rdval = 8'h00;
        endcase
    end

    logic [7:0] rxbyte;
    assign rxbyte = {sh[6:0], sda_f};

    always_ff @(posedge clk) begin
        if (rst) begin
            state <= IDLE;
            sda_o <= 1'b1;
            pc    <= 4'd0;
            sh    <= 8'd0;
            tx    <= 8'd0;
            rw    <= 1'b0;
            ptr   <= 8'd0;
            regs0 <= 8'd0;
            regs1 <= 8'd0;
            regs2 <= 8'd0;
            regs3 <= 8'd0;
        end else begin
            if (start_c) begin
                state <= ADDR;
                pc    <= 4'd0;
                sda_o <= 1'b1;
            end else if (stop_c) begin
                state <= IDLE;
                pc    <= 4'd0;
                sda_o <= 1'b1;
            end else if (scl_rise) begin
                case (state)
                    ADDR, WRP, WRD: begin
                        if (pc < 4'd7) begin
                            sh <= rxbyte;
                            pc <= pc + 4'd1;
                        end else if (pc == 4'd7) begin
                            sh <= rxbyte;
                            pc <= 4'd8;
                            if (state == ADDR) begin
                                if (rxbyte[7:1] == 7'h3C) begin
                                    rw <= rxbyte[0];
                                end else begin
                                    state <= IDLE;
                                    sda_o <= 1'b1;
                                end
                            end else if (state == WRP) begin
                                ptr <= rxbyte;
                            end else begin
                                case (ptr)
                                    8'd0: regs0 <= rxbyte;
                                    8'd1: regs1 <= rxbyte;
                                    8'd2: regs2 <= rxbyte;
                                    8'd3: regs3 <= rxbyte;
                                    default: ;
                                endcase
                                ptr <= ptr + 8'd1;
                            end
                        end else if (pc == 4'd8) begin
                            pc <= 4'd9;
                        end
                    end
                    RD: begin
                        if (pc < 4'd8) begin
                            pc <= pc + 4'd1;
                        end else if (pc == 4'd8) begin
                            if (sda_f) begin
                                state <= IDLE;
                                sda_o <= 1'b1;
                            end else begin
                                pc <= 4'd9;
                            end
                        end
                    end
                    default: ;
                endcase
            end else if (scl_fall) begin
                case (state)
                    ADDR, WRP, WRD: begin
                        if (pc == 4'd8) begin
                            sda_o <= 1'b0;   // acknowledge
                        end else if (pc == 4'd9) begin
                            pc <= 4'd0;
                            if (state == ADDR) begin
                                if (rw) begin
                                    state <= RD;
                                    tx    <= rdval;
                                    sda_o <= rdval[7];
                                    ptr   <= ptr + 8'd1;
                                end else begin
                                    state <= WRP;
                                    sda_o <= 1'b1;
                                end
                            end else if (state == WRP) begin
                                state <= WRD;
                                sda_o <= 1'b1;
                            end else begin
                                sda_o <= 1'b1;
                            end
                        end
                    end
                    RD: begin
                        if (pc >= 4'd1 && pc <= 4'd7) begin
                            sda_o <= tx[3'd7 - pc[2:0]];
                        end else if (pc == 4'd8) begin
                            sda_o <= 1'b1;
                        end else if (pc == 4'd9) begin
                            pc    <= 4'd0;
                            tx    <= rdval;
                            sda_o <= rdval[7];
                            ptr   <= ptr + 8'd1;
                        end
                    end
                    default: ;
                endcase
            end
        end
    end

endmodule
