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

    typedef enum logic [2:0] {M_IDLE, M_ADDR, M_WPTR, M_WDATA, M_RDATA} mode_t;

    // ---------------- input synchronisation and glitch filter ----------------
    logic s_scl, s_sda;
    logic f_scl, f_sda;
    logic p_scl, p_sda;
    logic [2:0] cnt_scl, cnt_sda;

    always_ff @(posedge clk) begin
        if (rst) begin
            s_scl <= 1'b1; s_sda <= 1'b1;
            f_scl <= 1'b1; f_sda <= 1'b1;
            p_scl <= 1'b1; p_sda <= 1'b1;
            cnt_scl <= 3'd0; cnt_sda <= 3'd0;
        end else begin
            s_scl <= scl;
            s_sda <= sda_i;
            p_scl <= f_scl;
            p_sda <= f_sda;

            if (s_scl == f_scl) cnt_scl <= 3'd0;
            else if (cnt_scl == 3'd4) begin
                f_scl   <= s_scl;
                cnt_scl <= 3'd0;
            end else cnt_scl <= cnt_scl + 3'd1;

            if (s_sda == f_sda) cnt_sda <= 3'd0;
            else if (cnt_sda == 3'd4) begin
                f_sda   <= s_sda;
                cnt_sda <= 3'd0;
            end else cnt_sda <= cnt_sda + 3'd1;
        end
    end

    logic scl_rise, scl_fall, start_c, stop_c;
    assign scl_rise = f_scl & ~p_scl;
    assign scl_fall = ~f_scl & p_scl;
    assign start_c  = f_scl & p_sda & ~f_sda;
    assign stop_c   = f_scl & ~p_sda & f_sda;

    // ---------------- registers and state ----------------
    logic [7:0] regs [0:3];
    logic [7:0] ptr;
    logic [7:0] shreg;
    logic [7:0] txb;
    logic [3:0] k;
    mode_t      mode;
    logic       mack_ok;

    assign reg0_o = regs[0];
    assign reg1_o = regs[1];
    assign reg2_o = regs[2];
    assign reg3_o = regs[3];

    logic [7:0] rd;
    always_comb begin
        case (ptr)
            8'd0:    rd = regs[0];
            8'd1:    rd = regs[1];
            8'd2:    rd = regs[2];
            8'd3:    rd = regs[3];
            8'd4:    rd = reg4_i;
            8'd5:    rd = reg5_i;
            8'd6:    rd = reg6_i;
            8'd7:    rd = reg7_i;
            default: rd = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            regs[0] <= 8'h00; regs[1] <= 8'h00;
            regs[2] <= 8'h00; regs[3] <= 8'h00;
            ptr     <= 8'h00;
            shreg   <= 8'h00;
            txb     <= 8'h00;
            k       <= 4'd0;
            mode    <= M_IDLE;
            mack_ok <= 1'b0;
            sda_o   <= 1'b1;
        end else begin
            if (start_c) begin
                mode  <= M_ADDR;
                k     <= 4'd0;
                sda_o <= 1'b1;
            end else if (stop_c) begin
                mode  <= M_IDLE;
                k     <= 4'd0;
                sda_o <= 1'b1;
            end else if (scl_rise) begin
                if (mode != M_IDLE) begin
                    if (k < 4'd8) begin
                        if (mode == M_ADDR || mode == M_WPTR || mode == M_WDATA)
                            shreg <= {shreg[6:0], f_sda};
                        k <= k + 4'd1;
                    end else if (k == 4'd8) begin
                        if (mode == M_RDATA) mack_ok <= ~f_sda;
                        k <= 4'd9;
                    end
                end
            end else if (scl_fall) begin
                if (mode != M_IDLE) begin
                    if (k == 4'd9) begin
                        k     <= 4'd0;
                        sda_o <= 1'b1;
                        if (mode == M_RDATA) begin
                            if (mack_ok) begin
                                txb   <= rd;
                                ptr   <= ptr + 8'd1;
                                sda_o <= rd[7];
                            end else begin
                                mode <= M_IDLE;
                            end
                        end
                    end else if (k == 4'd8) begin
                        case (mode)
                            M_ADDR: begin
                                if (shreg[7:1] == 7'h3C) begin
                                    sda_o   <= 1'b0;
                                    mack_ok <= 1'b1;
                                    mode    <= shreg[0] ? M_RDATA : M_WPTR;
                                end else begin
                                    mode  <= M_IDLE;
                                    sda_o <= 1'b1;
                                end
                            end
                            M_WPTR: begin
                                ptr   <= shreg;
                                sda_o <= 1'b0;
                                mode  <= M_WDATA;
                            end
                            M_WDATA: begin
                                if (ptr[7:2] == 6'd0)
                                    regs[ptr[1:0]] <= shreg;
                                ptr   <= ptr + 8'd1;
                                sda_o <= 1'b0;
                            end
                            M_RDATA: begin
                                sda_o <= 1'b1;
                            end
                            default: sda_o <= 1'b1;
                        endcase
                    end else begin
                        if (mode == M_RDATA)
                            sda_o <= txb[3'd7 - k[2:0]];
                    end
                end
            end
        end
    end

endmodule
